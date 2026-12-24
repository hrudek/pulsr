import Foundation
import HealthKit
import Observation
import OSLog
import WatchConnectivity
import WatchKit

/// Runs an energy-efficient cycling `HKWorkoutSession` on Apple Watch and mirrors live
/// heart rate telemetry and Watch battery level to the companion iPhone over watchOS 10+ Workout Mirroring.
/// On the direct path it advertises as a heart rate sensor itself and does not mirror.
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
    private var broadcaster: WatchHeartRateBroadcaster?
    private var lastHeartRateAt = Date.distantPast

    private(set) var settings: PulsrSettings
    private(set) var state: PulsrWatchState = .idle
    private(set) var currentBPM: Int?
    private(set) var isMirroringActive: Bool = false
    private(set) var lastError: String?
    private(set) var isDemoMode: Bool = false
    private(set) var route = WatchHeartRateRoute()
    private(set) var directStatus: WatchHeartRateBroadcaster.Status?
    private(set) var stoppedAfterDisconnect = false
    /// Path for the next session started on the Watch.
    var chosenPath: HeartRatePath {
        didSet { chosenPath.save(to: defaults) }
    }

    private override init() {
        self.defaults = UserDefaults(suiteName: PulsrConstants.appGroupID) ?? .standard
        self.settings = PulsrSettings.load(from: defaults)
        self.chosenPath = HeartRatePath.load(from: defaults)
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
        return settings.activeZoneProfile.zone(for: bpm)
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
        await startSession(using: configuration, origin: .phone)
    }

    func startLocally() async {
        if isDemoMode {
            configureDemoMode()
            return
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .cycling
        configuration.locationType = settings.locationMode == .indoor ? .indoor : .outdoor
        await startSession(using: configuration, origin: .watch)
    }

    func stop(saveWorkout: Bool? = nil) async {
        let shouldSave = saveWorkout ?? (settings.workoutMode == .saveWorkout)
        guard let activeSession = session, let activeBuilder = builder else {
            state = .idle
            isMirroringActive = false
            currentBPM = nil
            keepAliveTask?.cancel()
            await endRoute()
            return
        }

        state = .stopping
        keepAliveTask?.cancel()
        keepAliveTask = nil

        let run = route.run
        let wasDirect = route.active == .direct
        await endRoute()
        if !wasDirect {
            await sendStatus(.ended)
        }

        activeSession.delegate = nil
        activeBuilder.delegate = nil
        if session === activeSession {
            session = nil
            builder = nil
        }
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

        guard route.run == run else { return }
        isMirroringActive = false
        currentBPM = nil
        state = .idle
    }

    private func startSession(using configuration: HKWorkoutConfiguration, origin: WatchHeartRateRoute.Origin) async {
        guard !isRunning else {
            if origin == .phone, route.active == .direct {
                await apply(route.phoneRequestedSession(), for: route.run)
            } else if route.active != .direct {
                await startMirroring(for: route.run)
            }
            return
        }

        lastError = nil
        directStatus = nil
        stoppedAfterDisconnect = false
        isMirroringActive = false
        let run = route.begin(origin: origin, chosen: chosenPath)
        state = .starting
        currentSessionID = UUID().uuidString

        do {
            try await requestHealthAuthorization()
            guard let initialPath = route.path(for: run) else { return }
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

            if initialPath == .viaPhone {
                guard await startMirroring(for: run) else { return }
            }

            let startDate = Date()
            newSession.startActivity(with: startDate)
            try await newBuilder.beginCollection(at: startDate)
            guard let path = route.path(for: run) else { return }

            state = .running
            if path == .direct {
                startDirectBroadcast(for: run)
            } else {
                if initialPath == .direct {
                    guard await startMirroring(for: run) else { return }
                }
                await sendStatus(.running)
                guard route.path(for: run) != nil else { return }
                startKeepAliveLoop(for: run)
            }
            logger.info("Started PulsrWatch cycling workout session (indoor=\(configuration.locationType == .indoor))")
        } catch {
            guard route.path(for: run) != nil else { return }
            logger.error("Failed starting Watch workout session: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
            state = .failed
            session = nil
            builder = nil
            isMirroringActive = false
            await endRoute()
        }
    }

    private func startDirectBroadcast(for run: WatchHeartRateRoute.Run) {
        let broadcaster = WatchHeartRateBroadcaster(name: settings.advertisedName) { [weak self] status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleDirectStatus(status, for: run)
                }
            }
        }
        self.broadcaster = broadcaster
        endWaitingPhoneBridge()
        publishBatteryLevel()
        broadcaster.start()

        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.isRunning, self.route.path(for: run) == .direct else { break }
                let now = Date()
                if self.route.shouldAutoStop(at: now, settings: self.settings) {
                    self.logger.info("Auto-stop after bike computer disconnect")
                    self.stoppedAfterDisconnect = true
                    Task {
                        guard self.route.path(for: run) != nil else { return }
                        await self.stop()
                    }
                    break
                }
                self.publishHeartRate(at: now)
                self.publishBatteryLevel()
            }
        }
    }

    private func handleDirectStatus(_ status: WatchHeartRateBroadcaster.Status, for run: WatchHeartRateRoute.Run) {
        guard route.path(for: run) == .direct else { return }
        directStatus = status
        let effects = route.broadcastChanged(to: status.phase, now: Date())
        guard !effects.isEmpty else { return }
        logger.warning("Direct broadcast failed, switching to iPhone")
        Task { await apply(effects, for: run) }
    }

    private func apply(_ effects: [WatchHeartRateRoute.Effect], for run: WatchHeartRateRoute.Run) async {
        for effect in effects {
            guard route.path(for: run) != nil else { return }
            switch effect {
            case .stopDirectBroadcast:
                keepAliveTask?.cancel()
                await stopBroadcaster()
            case .startMirroring:
                guard session != nil, state == .running || state == .paused else { continue }
                guard await startMirroring(for: run) else { return }
                await sendStatus(state)
                guard route.path(for: run) != nil else { return }
                startKeepAliveLoop(for: run)
            }
        }
    }

    private func endRoute() async {
        route.end()
        await stopBroadcaster()
    }

    private func stopBroadcaster() async {
        let stopping = broadcaster
        broadcaster = nil
        await stopping?.stop()
    }

    /// An iPhone still waiting for the Watch would advertise a second sensor.
    private func endWaitingPhoneBridge() {
        sendOverWatchConnectivity(.status(WatchStatusUpdate(
            workoutState: .ended,
            watchBatteryPercent: currentBatteryPercent(),
            sessionID: currentSessionID
        )))
    }

    private func publishHeartRate(at now: Date) {
        broadcaster?.publishHeartRate(.current(
            bpm: currentBPM ?? 0,
            receivedAt: lastHeartRateAt,
            now: now,
            staleAfter: Double(settings.staleHeartRateSeconds)
        ))
    }

    private func publishBatteryLevel() {
        if let percent = currentBatteryPercent() {
            broadcaster?.publishBatteryLevel(percent)
        }
    }

    /// Returns `false` when `run` was stopped meanwhile. The iPhone may then have attached to the ended session
    /// after it was told to stop, so it is told again.
    @discardableResult
    private func startMirroring(for run: WatchHeartRateRoute.Run) async -> Bool {
        await ensureMirroringStarted()
        guard route.path(for: run) == nil else { return true }
        if route.active == nil { endWaitingPhoneBridge() }
        return false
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

    private func startKeepAliveLoop(for run: WatchHeartRateRoute.Run) {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.isRunning, self.route.path(for: run) != nil else { break }
                if !self.isMirroringActive {
                    guard await self.startMirroring(for: run) else { break }
                }
                await self.sendStatus(self.state)
            }
        }
    }

    private func handleCollectedHeartRate(_ bpm: Int) async {
        currentBPM = bpm
        lastHeartRateAt = Date()
        if route.active == .direct {
            publishHeartRate(at: lastHeartRateAt)
            return
        }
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
        case .stop where route.active == .direct, .ping where route.active == .direct:
            logger.info("Ignored iPhone command during a direct session")
        case .stop(let saveWorkout):
            logger.info("Received stop command from iPhone (saveWorkout=\(saveWorkout))")
            await stop(saveWorkout: saveWorkout)
        case .configure(let config):
            applyConfiguration(config)
        case .ping:
            await sendStatus(state)
        }
    }

    private func applyConfiguration(_ configuration: WatchConfigurationSnapshot) {
        settings.apply(configuration)
        settings.save(to: defaults)
    }

    private func sendStatus(_ workoutState: PulsrWatchState) async {
        await sendMessage(.status(WatchStatusUpdate(
            workoutState: workoutState,
            watchBatteryPercent: currentBatteryPercent(),
            detail: nil,
            sessionID: currentSessionID
        )))
    }

    private func sendMessage(_ message: PulsrMessage) async {
        guard let payload = try? PulsrMessageCodec.encode(message) else { return }
        let run = route.run
        let belongsToRunningSession = route.active != nil

        if let session {
            do {
                try await session.sendToRemoteWorkoutSession(data: payload)
                if route.path(for: run) != nil { isMirroringActive = true }
                return
            } catch {
                logger.warning("Mirroring send failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        // After a stop this would arrive behind `.ended` and make the iPhone advertise again.
        guard !belongsToRunningSession || route.path(for: run) != nil else { return }
        sendOverWatchConnectivity(message)
    }

    private func sendOverWatchConnectivity(_ message: PulsrMessage) {
        guard let payload = try? PulsrMessageCodec.encode(message) else { return }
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
        route.begin(origin: .watch, chosen: chosenPath)
        isMirroringActive = chosenPath == .viaPhone
        directStatus = chosenPath == .direct
            ? WatchHeartRateBroadcaster.Status(phase: .connected(subscribers: 1), diagnostics: "Demo")
            : nil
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
                await self.endRoute()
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
            await self.endRoute()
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

        let source = ObjectIdentifier(workoutBuilder)
        Task { @MainActor [weak self] in
            guard let self, let builder = self.builder, ObjectIdentifier(builder) == source else { return }
            await self.handleCollectedHeartRate(bpm)
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

extension WatchWorkoutController: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        // A context received by an older build is not delivered again after an update.
        guard let configuration = WatchConfigurationSnapshot(applicationContext: session.receivedApplicationContext)
        else { return }
        Task { @MainActor [weak self] in
            self?.applyConfiguration(configuration)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let configuration = WatchConfigurationSnapshot(applicationContext: applicationContext) else { return }
        Task { @MainActor [weak self] in
            self?.applyConfiguration(configuration)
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
