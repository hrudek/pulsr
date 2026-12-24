import Foundation
import Observation
import OSLog
import UIKit

/// Main iOS coordinator binding CoreBluetooth peripheral streaming, Apple Watch Workout Mirroring,
/// the deterministic session state machine, and SwiftUI cockpit state.
@MainActor
@Observable
final class PulsrController {
    static let shared = PulsrController()

    private let logger = Logger(subsystem: "dev.rudek.pulsr", category: "Controller")
    private let defaults: UserDefaults
    private var peripheral: HeartRatePeripheralManager?
    private let workoutManager = CompanionWorkoutManager()

    private(set) var stateMachine: BridgeSessionStateMachine
    private(set) var healthAccessState: HealthAccessState = .unknown
    private(set) var now: Date = Date()
    private(set) var heartRateHistory: [Int] = []
    private(set) var statusBannerOverride: String?
    private(set) var isDemoMode: Bool = false

    private var tickTask: Task<Void, Never>?
    private var hasBootstrapped = false
    private var hasPerformedAutoStart = false
    private var zoneRefreshTask: Task<Void, Never>?

    private init() {
        self.defaults = UserDefaults(suiteName: PulsrConstants.appGroupID) ?? .standard
        let saved = PulsrSettings.load(from: defaults)
        self.stateMachine = BridgeSessionStateMachine(settings: saved)
    }

    var settings: PulsrSettings {
        stateMachine.settings
    }

    var pipelineStage: BridgePipelineStage {
        stateMachine.pipelineStage(at: now)
    }

    var displayedBPM: Int? {
        guard let bpm = stateMachine.lastBPM, bpm > 0, !stateMachine.isHeartRateStale(at: now) else {
            return nil
        }
        return bpm
    }

    var currentZone: HeartRateZone? {
        guard let bpm = displayedBPM else { return nil }
        return settings.activeZoneProfile.zone(for: bpm)
    }

    var disconnectSecondsRemaining: Int? {
        stateMachine.disconnectSecondsRemaining(at: now)
    }

    var isStreaming: Bool {
        stateMachine.isBridgeActive && stateMachine.subscribedCentralCount > 0
    }

    func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        if UserDefaults.standard.bool(forKey: "PulsrDemoMode") {
            configureDemoMode()
            return
        }

        workoutManager.bootstrap(callbacks: CompanionWorkoutManager.Callbacks(
            onMirroringAttached: { [weak self] sessionID in
                guard let self else { return }
                let now = Date()
                self.now = now
                let effects = self.stateMachine.mirroringSessionAttached(sessionID: sessionID, now: now)
                self.apply(effects)
            },
            onMirroringMessage: { [weak self] message in
                guard let self else { return }
                let now = Date()
                self.now = now
                if case .telemetry(let t) = message, t.bpm > 0 {
                    self.recordHistory(bpm: t.bpm)
                }
                let effects = self.stateMachine.receiveWatchMessage(message, now: now)
                self.apply(effects)
            },
            onMirroringDisconnected: { [weak self] detail in
                guard let self else { return }
                let effects = self.stateMachine.mirroringSessionDisconnected(error: detail)
                self.apply(effects)
            },
            onWatchSessionReady: { [weak self] in
                guard let self else { return }
                self.workoutManager.syncSettingsToWatch(self.settings.watchConfiguration)
            }
        ))

        peripheral = HeartRatePeripheralManager(callbacks: HeartRatePeripheralManager.Callbacks(
            onStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let effects = self.stateMachine.bluetoothStateChanged(state)
                    self.apply(effects)
                }
            },
            onRestored: { [weak self] advertising, subscribers in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.stateMachine.peripheralRestored(
                        isAdvertising: advertising,
                        subscribedCount: subscribers,
                        now: Date()
                    )
                    self.updateIdleTimer()
                }
            },
            onCentralSubscribed: { [weak self] count in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let now = Date()
                    self.now = now
                    let effects = self.stateMachine.centralSubscribed(totalCount: count, now: now)
                    self.apply(effects)
                }
            },
            onCentralUnsubscribed: { [weak self] count in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let now = Date()
                    self.now = now
                    let effects = self.stateMachine.centralUnsubscribed(totalCount: count, now: now)
                    self.apply(effects)
                }
            },
            onAdvertisingError: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.statusBannerOverride = "Bluetooth-Werbung fehlgeschlagen: \(message)"
                }
            }
        ))

        startHeartbeatTimer()
        Task {
            healthAccessState = await workoutManager.refreshHealthAuthorizationStatus()
        }
    }

    func handleBecameActive() {
        now = Date()
        guard !isDemoMode else { return }

        Task {
            healthAccessState = await workoutManager.refreshHealthAuthorizationStatus()
            if !hasPerformedAutoStart && settings.autoStartOnLaunch && !stateMachine.isBridgeActive {
                hasPerformedAutoStart = true
                if healthAccessState == .authorized {
                    startBridge()
                }
            }
            refreshZoneData()
        }
        updateIdleTimer()
    }

    func handleEnteredBackground() {
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func requestHealthAccess() async {
        guard !isDemoMode else {
            healthAccessState = .authorized
            return
        }
        healthAccessState = await workoutManager.requestHealthAuthorization()
        refreshZoneData()
    }

    private func refreshZoneData() {
        guard healthAccessState == .authorized, zoneRefreshTask == nil else { return }
        zoneRefreshTask = Task {
            await workoutManager.requestZoneAuthorizationIfNeeded()
            let data = await workoutManager.readZoneData(keeping: settings.healthZoneData)
            if data != settings.healthZoneData {
                updateSettings { $0.healthZoneData = data }
            }
            zoneRefreshTask = nil
        }
    }

    func startBridge() {
        statusBannerOverride = nil
        now = Date()
        if isDemoMode {
            configureDemoMode()
            return
        }

        Task {
            if healthAccessState == .needsAuthorization || healthAccessState == .unknown {
                healthAccessState = await workoutManager.requestHealthAuthorization()
            }
            let effects = stateMachine.startBridge(now: Date())
            apply(effects)
            refreshZoneData()
        }
    }

    func stopBridge(saveWorkout: Bool? = nil) {
        statusBannerOverride = nil
        now = Date()
        let effects = stateMachine.stopBridge(saveWorkout: saveWorkout)
        apply(effects)
    }

    func updateSettings(_ mutate: (inout PulsrSettings) -> Void) {
        var updated = settings
        mutate(&updated)
        updated = updated.normalized()
        updated.save(to: defaults)
        let effects = stateMachine.updateSettings(updated)
        workoutManager.syncSettingsToWatch(updated.watchConfiguration)
        apply(effects)
    }

    /// Writes the readiness file used by `scripts/local-simulator.sh` after the first UI frame appears.
    func markReadyForSimulator() {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("pulsr-ready")
        try? Data("ready\n".utf8).write(to: marker)
    }

    private func apply(_ effects: [BridgeEffect]) {
        for effect in effects {
            switch effect {
            case .startAdvertising(let name):
                peripheral?.startAdvertising(name: name)
            case .stopAdvertising:
                peripheral?.stopAdvertising()
            case .launchWatchApp(let locationMode):
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        try await self.workoutManager.launchWatchApp(locationMode: locationMode)
                    } catch {
                        self.logger.error("startWatchApp failed: \(error.localizedDescription, privacy: .public)")
                        self.stateMachine.watchLaunchFailed(error.localizedDescription)
                    }
                }
            case .sendWatchCommand(let command):
                Task { [weak self] in
                    await self?.workoutManager.sendCommand(command)
                }
            case .publishHeartRate(let measurement):
                peripheral?.publishHeartRate(measurement)
            case .publishBatteryLevel(let percent):
                peripheral?.publishBatteryLevel(percent)
            case .notifyBikeComputerConnected:
                let feedback = UINotificationFeedbackGenerator()
                feedback.prepare()
                feedback.notificationOccurred(.success)
            case .autoStopTriggered:
                statusBannerOverride = "Automatisch beendet nach Trennung des Radcomputers."
                logger.info("Auto-stop triggered after BLE disconnect grace window")
            }
        }
        updateIdleTimer()
    }

    private func startHeartbeatTimer() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                let now = Date()
                self.now = now
                let effects = self.stateMachine.tick(now: now)
                self.apply(effects)
            }
        }
    }

    private func recordHistory(bpm: Int) {
        heartRateHistory.append(bpm)
        if heartRateHistory.count > 36 {
            heartRateHistory.removeFirst(heartRateHistory.count - 36)
        }
    }

    private func updateIdleTimer() {
        let waiting = stateMachine.isBridgeActive
            && stateMachine.subscribedCentralCount == 0
            && settings.keepScreenAwakeWhileWaiting
        UIApplication.shared.isIdleTimerDisabled = waiting
    }

    private func configureDemoMode() {
        isDemoMode = true
        healthAccessState = .authorized
        let t = Date()
        now = t
        _ = stateMachine.bluetoothStateChanged(.poweredOn)
        _ = stateMachine.startBridge(now: t)
        _ = stateMachine.mirroringSessionAttached(sessionID: "demo", now: t)
        _ = stateMachine.receiveWatchMessage(
            .telemetry(HeartRateTelemetry(
                bpm: 148,
                timestamp: t.timeIntervalSince1970,
                sensorContact: true,
                watchBatteryPercent: 86,
                workoutState: .running,
                sessionID: "demo"
            )),
            now: t
        )
        _ = stateMachine.centralSubscribed(totalCount: 1, now: t)
        var demoSettings = settings
        demoSettings.healthZoneData = HealthZoneData(restingHeartRate: 60, observedMaxHeartRate: 180)
        _ = stateMachine.updateSettings(demoSettings)
        heartRateHistory = [
            124, 126, 129, 131, 134, 136, 138, 139, 141, 143, 142, 144,
            145, 147, 149, 151, 150, 148, 147, 149, 152, 154, 153, 150,
            148, 146, 147, 148,
        ]
    }
}
