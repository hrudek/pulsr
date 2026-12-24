import Foundation
import HealthKit
import OSLog
import WatchConnectivity

enum HealthAccessState: String, Sendable, Equatable {
    case unknown
    case unavailable
    case needsAuthorization
    case authorized
}

/// Manages HealthKit authorization, launching the companion Apple Watch workout app,
/// receiving watchOS 10+ / iOS 17+ Workout Mirroring sessions, and syncing settings via WatchConnectivity.
@MainActor
final class CompanionWorkoutManager: NSObject {
    struct Callbacks {
        var onMirroringAttached: @MainActor (String?) -> Void
        var onMirroringMessage: @MainActor (PulsrMessage) -> Void
        var onMirroringDisconnected: @MainActor (String?) -> Void
        var onWatchSessionReady: @MainActor () -> Void
    }

    private let logger = Logger(subsystem: "dev.rudek.pulsr", category: "CompanionHealth")
    private let healthStore = HKHealthStore()
    private let zoneReader: HeartRateZoneReader
    private let typesToShare: Set<HKSampleType> = [HKObjectType.workoutType()]
    /// Reads the bridge cannot work without. Only these decide `healthAccessState`, so a new zone type
    /// that has not been asked for yet never blocks the auto-start.
    private let bridgeReadTypes: Set<HKObjectType> = [
        HKObjectType.workoutType(),
        HKQuantityType(.heartRate),
    ]
    private var mirroredSession: HKWorkoutSession?
    private var callbacks: Callbacks?
    private var isBootstrapped = false

    private(set) var healthAccessState: HealthAccessState = .unknown

    override init() {
        zoneReader = HeartRateZoneReader(healthStore: healthStore)
        super.init()
    }

    func bootstrap(callbacks: Callbacks) {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        self.callbacks = callbacks

        if HKHealthStore.isHealthDataAvailable() {
            registerMirroringHandler()
        } else {
            healthAccessState = .unavailable
        }

        if WCSession.isSupported() {
            let wcSession = WCSession.default
            wcSession.delegate = self
            wcSession.activate()
        }
    }

    func refreshHealthAuthorizationStatus() async -> HealthAccessState {
        guard HKHealthStore.isHealthDataAvailable() else {
            healthAccessState = .unavailable
            return .unavailable
        }

        do {
            let status = try await healthStore.statusForAuthorizationRequest(toShare: typesToShare, read: bridgeReadTypes)
            switch status {
            case .unnecessary:
                healthAccessState = .authorized
            case .shouldRequest, .unknown:
                healthAccessState = .needsAuthorization
            @unknown default:
                healthAccessState = .needsAuthorization
            }
        } catch {
            logger.error("Failed checking HealthKit status: \(error.localizedDescription, privacy: .public)")
            healthAccessState = .needsAuthorization
        }
        return healthAccessState
    }

    func requestHealthAuthorization() async -> HealthAccessState {
        guard HKHealthStore.isHealthDataAvailable() else {
            healthAccessState = .unavailable
            return .unavailable
        }

        do {
            try await healthStore.requestAuthorization(
                toShare: typesToShare,
                read: bridgeReadTypes.union(HeartRateZoneReader.readTypes)
            )
            healthAccessState = .authorized
        } catch {
            logger.error("HealthKit authorization failed: \(error.localizedDescription, privacy: .public)")
            healthAccessState = .needsAuthorization
        }
        return healthAccessState
    }

    /// Asks for zone data that existing users were never asked for. A refusal only affects the zones.
    func requestZoneAuthorizationIfNeeded() async {
        do {
            let status = try await healthStore.statusForAuthorizationRequest(
                toShare: [],
                read: HeartRateZoneReader.readTypes
            )
            guard status == .shouldRequest else { return }
            try await healthStore.requestAuthorization(toShare: [], read: HeartRateZoneReader.readTypes)
        } catch {
            logger.error("Zone authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func readZoneData(keeping previous: HealthZoneData) async -> HealthZoneData {
        await zoneReader.read(keeping: previous)
    }

    func launchWatchApp(locationMode: PulsrLocationMode) async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw NSError(
                domain: "dev.rudek.pulsr",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "HealthKit ist auf diesem Gerät nicht verfügbar."]
            )
        }

        let config = HKWorkoutConfiguration()
        config.activityType = .cycling
        config.locationType = locationMode == .indoor ? .indoor : .outdoor

        logger.info("Launching PulsrWatch via HKHealthStore.startWatchApp (location: \(locationMode.rawValue, privacy: .public))")
        try await healthStore.startWatchApp(toHandle: config)
    }

    func sendCommand(_ command: CompanionCommand) async {
        guard let payload = try? PulsrMessageCodec.encode(.command(command)) else { return }

        if let session = mirroredSession {
            do {
                try await session.sendToRemoteWorkoutSession(data: payload)
                logger.info("Sent command to Watch over Workout Mirroring")
                return
            } catch {
                logger.warning("Workout Mirroring send failed, falling back to WCSession: \(error.localizedDescription, privacy: .public)")
            }
        }

        if WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable {
            WCSession.default.sendMessageData(payload, replyHandler: nil) { [logger] error in
                logger.warning("WCSession command fallback failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func syncSettingsToWatch(_ settings: WatchConfigurationSnapshot) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(settings.applicationContext)
    }

    private func registerMirroringHandler() {
        healthStore.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor [weak self] in
                self?.attachMirroredSession(session)
            }
        }
        logger.info("Registered HKHealthStore.workoutSessionMirroringStartHandler")
    }

    private func attachMirroredSession(_ session: HKWorkoutSession) {
        if let existing = mirroredSession, existing !== session {
            existing.delegate = nil
        }
        mirroredSession = session
        session.delegate = self
        logger.info("Attached mirrored HKWorkoutSession (state=\(session.state.rawValue))")
        callbacks?.onMirroringAttached(nil)
    }
}

extension CompanionWorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.mirroredSession === workoutSession else { return }
            self.logger.info("Mirrored session state: \(fromState.rawValue) -> \(toState.rawValue)")
            if toState == .ended || toState == .stopped {
                self.callbacks?.onMirroringMessage(.status(WatchStatusUpdate(
                    workoutState: .ended,
                    watchBatteryPercent: nil,
                    detail: nil,
                    sessionID: ""
                )))
                self.mirroredSession = nil
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.mirroredSession === workoutSession else { return }
            self.logger.error("Mirrored session error: \(message, privacy: .public)")
            self.callbacks?.onMirroringDisconnected(message)
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession data: [Data]
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            for chunk in data {
                do {
                    let message = try PulsrMessageCodec.decode(chunk)
                    self.callbacks?.onMirroringMessage(message)
                } catch {
                    self.logger.error("Failed decoding Watch mirroring payload: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didDisconnectFromRemoteDeviceWithError error: (any Error)?
    ) {
        let detail = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.mirroredSession === workoutSession else { return }
            self.logger.warning("Mirrored session disconnected: \(detail ?? "none", privacy: .public)")
            self.callbacks?.onMirroringDisconnected(detail)
        }
    }
}

extension CompanionWorkoutManager: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        notifyWatchSessionReady()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        notifyWatchSessionReady()
    }

    private nonisolated func notifyWatchSessionReady() {
        Task { @MainActor [weak self] in
            self?.callbacks?.onWatchSessionReady()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let message = try? PulsrMessageCodec.decode(messageData) else { return }
        Task { @MainActor [weak self] in
            self?.callbacks?.onMirroringMessage(message)
        }
    }
}
