import Foundation
import HealthKit
import Observation
import OSLog
import WatchConnectivity
import WatchKit

/// Runs an energy-efficient cycling `HKWorkoutSession` on Apple Watch and mirrors live
/// heart rate telemetry and Watch battery level to the companion iPhone over watchOS 10+ Workout Mirroring.
@MainActor
@Observable
final class WatchWorkoutController: NSObject {
    static let shared = WatchWorkoutController()

    private let logger = Logger(subsystem: "dev.rudek.pulsr.watch", category: "WatchWorkout")
    private let healthStore = HKHealthStore()
    private let defaults: UserDefaults

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var currentSessionID: String = UUID().uuidString
    private var keepAliveTask: Task<Void, Never>?

    private(set) var settings: PulsrSettings
    private(set) var state: PulsrWatchState = .idle
    private(set) var currentBPM: Int?
    private(set) var isMirroringActive: Bool = false
    private(set) var lastError: String?
    private(set) var isDemoMode: Bool = false

    private override init() {
        self.defaults = UserDefaults(suiteName: PulsrConstants.appGroupID) ?? .standard
        self.settings = PulsrSettings.load(from: defaults)
        super.init()
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        if WCSession.isSupported() {
            let wcSession = WCSession.default
            wcSession.delegate = self
            wcSession.activate()
        }
        if UserDefaults.standard.bool(forKey: "PulsrDemoMode") {
            configureDemoMode()
        }
    }

    var currentZone: HeartRateZone? {
        guard let bpm = currentBPM, bpm > 0 else { return nil }
        return HeartRateZone.evaluate(bpm: bpm, maxHeartRate: settings.maxHeartRate)
    }

    var isRunning: Bool {
        state == .starting || state == .running || state == .paused
    }

    func handleRemoteLaunch(configuration: HKWorkoutConfiguration) async {
        logger.info("Watch launched remotely via HKWorkoutConfiguration")
        let locationMode: PulsrLocationMode = configuration.locationType == .outdoor ? .outdoor : .indoor
        if settings.locationMode != locationMode {
            settings.locationMode = locationMode
            settings.save(to: defaults)
        }
        await startSession(using: configuration)
    }

    func startLocally() async {
        if isDemoMode {
            configureDemoMode()
            return
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .cycling
        configuration.locationType = settings.locationMode == .indoor ? .indoor : .outdoor
        await startSession(using: configuration)
    }

    func stop(saveWorkout: Bool? = nil) async {
        let shouldSave = saveWorkout ?? (settings.workoutMode == .saveWorkout)
        guard let activeSession = session, let activeBuilder = builder else {
            state = .idle
            isMirroringActive = false
            currentBPM = nil
            keepAliveTask?.cancel()
            return
        }

        state = .stopping
        keepAliveTask?.cancel()
        keepAliveTask = nil

        await sendMessage(.status(WatchStatusUpdate(
            workoutState: .ended,
            watchBatteryPercent: currentBatteryPercent(),
            detail: nil,
            sessionID: currentSessionID
        )))

        activeSession.end()
        do {
            try await activeBuilder.endCollection(at: Date())
            if shouldSave {
                _ = try await activeBuilder.finishWorkout()
                logger.info("Finished and saved workout to Apple Health")
            } else {
                activeBuilder.discardWorkout()
                logger.info("Discarded sensor-only workout session (no Apple Health duplicate)")
            }
        } catch {
            logger.error("Error ending workout collection: \(error.localizedDescription, privacy: .public)")
            activeBuilder.discardWorkout()
        }

        activeSession.delegate = nil
        activeBuilder.delegate = nil
        session = nil
        builder = nil
        isMirroringActive = false
        currentBPM = nil
        state = .idle
    }

    private func startSession(using configuration: HKWorkoutConfiguration) async {
        guard !isRunning else {
            await ensureMirroringStarted()
            return
        }

        lastError = nil
        state = .starting
        currentSessionID = UUID().uuidString

        do {
            try await requestHealthAuthorization()
            let newSession = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let newBuilder = newSession.associatedWorkoutBuilder()
            newBuilder.dataSource = HKLiveWorkoutDataSource(
                healthStore: healthStore,
                workoutConfiguration: configuration
            )

            newSession.delegate = self
            newBuilder.delegate = self

            session = newSession
            builder = newBuilder

            await ensureMirroringStarted()

            let startDate = Date()
            newSession.startActivity(with: startDate)
            try await newBuilder.beginCollection(at: startDate)

            state = .running
            await sendMessage(.status(WatchStatusUpdate(
                workoutState: .running,
                watchBatteryPercent: currentBatteryPercent(),
                detail: nil,
                sessionID: currentSessionID
            )))
            startKeepAliveLoop()
            logger.info("Started PulsrWatch cycling workout session (indoor=\(configuration.locationType == .indoor))")
        } catch {
            logger.error("Failed starting Watch workout session: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
            state = .failed
            session = nil
            builder = nil
            isMirroringActive = false
        }
    }

    private func ensureMirroringStarted() async {
        guard let session else { return }
        do {
            try await session.startMirroringToCompanionDevice()
            isMirroringActive = true
            logger.info("Started Workout Mirroring to companion iPhone")
        } catch {
            isMirroringActive = false
            logger.warning("startMirroringToCompanionDevice warning: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func requestHealthAuthorization() async throws {
        let typesToShare: Set<HKSampleType> = [HKObjectType.workoutType()]
        let typesToRead: Set<HKObjectType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
        ]
        try await healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead)
    }

    private func startKeepAliveLoop() {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.isRunning else { break }
                if !self.isMirroringActive {
                    await self.ensureMirroringStarted()
                }
                await self.sendMessage(.status(WatchStatusUpdate(
                    workoutState: self.state,
                    watchBatteryPercent: self.currentBatteryPercent(),
                    detail: nil,
                    sessionID: self.currentSessionID
                )))
            }
        }
    }

    private func handleCollectedHeartRate(_ bpm: Int) async {
        currentBPM = bpm
        let telemetry = HeartRateTelemetry(
            bpm: bpm,
            timestamp: Date().timeIntervalSince1970,
            sensorContact: bpm > 0,
            watchBatteryPercent: currentBatteryPercent(),
            workoutState: state,
            sessionID: currentSessionID
        )
        await sendMessage(.telemetry(telemetry))
    }

    private func handleCompanionCommand(_ command: CompanionCommand) async {
        switch command {
        case .stop(let saveWorkout):
            logger.info("Received stop command from iPhone (saveWorkout=\(saveWorkout))")
            await stop(saveWorkout: saveWorkout)
        case .configure(let config):
            settings.workoutMode = config.workoutMode
            settings.locationMode = config.locationMode
            settings.save(to: defaults)
        case .ping:
            await sendMessage(.status(WatchStatusUpdate(
                workoutState: state,
                watchBatteryPercent: currentBatteryPercent(),
                detail: nil,
                sessionID: currentSessionID
            )))
        }
    }

    private func sendMessage(_ message: PulsrMessage) async {
        guard let payload = try? PulsrMessageCodec.encode(message) else { return }

        if let session {
            do {
                try await session.sendToRemoteWorkoutSession(data: payload)
                isMirroringActive = true
                return
            } catch {
                logger.warning("Mirroring send failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        if WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable {
            WCSession.default.sendMessageData(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    private func currentBatteryPercent() -> Int? {
        BatteryLevelEncoder.percent(fromFraction: WKInterfaceDevice.current().batteryLevel)
    }

    private func configureDemoMode() {
        isDemoMode = true
        state = .running
        currentBPM = 148
        isMirroringActive = true
    }
}

extension WatchWorkoutController: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            switch toState {
            case .running:
                self.state = .running
            case .paused:
                self.state = .paused
            case .ended, .stopped:
                self.state = .idle
                self.isMirroringActive = false
            default:
                break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            self.lastError = message
            self.state = .failed
            self.isMirroringActive = false
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession data: [Data]
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            for chunk in data {
                guard let message = try? PulsrMessageCodec.decode(chunk) else { continue }
                if case .command(let command) = message {
                    await self.handleCompanionCommand(command)
                }
            }
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didDisconnectFromRemoteDeviceWithError error: (any Error)?
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            self.isMirroringActive = false
        }
    }
}

extension WatchWorkoutController: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        let hrType = HKQuantityType(.heartRate)
        guard collectedTypes.contains(hrType),
              let statistics = workoutBuilder.statistics(for: hrType),
              let quantity = statistics.mostRecentQuantity()
        else {
            return
        }
        let unit = HKUnit.count().unitDivided(by: .minute())
        let bpm = Int(quantity.doubleValue(for: unit).rounded())
        guard bpm > 0 else { return }

        Task { @MainActor [weak self] in
            await self?.handleCollectedHeartRate(bpm)
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

extension WatchWorkoutController: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {}

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let workoutRaw = applicationContext["workoutMode"] as? String
        let locationRaw = applicationContext["locationMode"] as? String
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let workoutRaw, let mode = PulsrWorkoutMode(rawValue: workoutRaw) {
                self.settings.workoutMode = mode
            }
            if let locationRaw, let mode = PulsrLocationMode(rawValue: locationRaw) {
                self.settings.locationMode = mode
            }
            self.settings.save(to: self.defaults)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let message = try? PulsrMessageCodec.decode(messageData),
              case .command(let command) = message
        else {
            return
        }
        Task { @MainActor [weak self] in
            await self?.handleCompanionCommand(command)
        }
    }
}
