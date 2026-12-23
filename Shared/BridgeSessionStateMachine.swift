import Foundation

public enum BluetoothAvailability: String, Sendable, Equatable {
    case unknown
    case resetting
    case unsupported
    case unauthorized
    case poweredOff
    case poweredOn
}

/// High-level user-facing stage of the Watch -> iPhone -> Bike Computer bridge pipeline.
public enum BridgePipelineStage: Sendable, Equatable {
    case idle
    case bluetoothUnavailable(BluetoothAvailability)
    case startingWatch
    case waitingForBikeComputer
    case streaming
    case reconnecting(secondsRemaining: Int?)
}

/// Side effects emitted by `BridgeSessionStateMachine` for the platform runtime to execute.
public enum BridgeEffect: Sendable, Equatable {
    case startAdvertising(name: String)
    case stopAdvertising
    case launchWatchApp(PulsrLocationMode)
    case sendWatchCommand(CompanionCommand)
    case publishHeartRate(HeartRateMeasurement)
    case publishBatteryLevel(Int)
    case notifyBikeComputerConnected
    case autoStopTriggered
}

/// Pure, deterministic state machine coordinating Watch mirroring, 1-Hz BLE keep-alive,
/// stale heart rate detection, reconnect handling, and auto-stop after BLE disconnect.
public struct BridgeSessionStateMachine: Sendable, Equatable {
    public private(set) var settings: PulsrSettings
    public private(set) var isBridgeActive: Bool = false
    public private(set) var isAdvertising: Bool = false
    public private(set) var bluetoothState: BluetoothAvailability = .unknown
    public private(set) var watchState: PulsrWatchState = .idle
    public private(set) var watchSessionID: String?
    public private(set) var isMirroringConnected: Bool = false
    public private(set) var lastBPM: Int?
    public private(set) var lastHeartRateAt: Date?
    public private(set) var lastSensorContact: Bool = false
    public private(set) var watchBatteryPercent: Int?
    public private(set) var subscribedCentralCount: Int = 0
    public private(set) var hasConnectedCentralInSession: Bool = false
    public private(set) var disconnectedSince: Date?
    public private(set) var lastError: String?

    public init(settings: PulsrSettings = .default) {
        self.settings = settings.normalized()
    }

    /// True if no fresh HR sample has arrived within `settings.staleHeartRateSeconds`.
    public func isHeartRateStale(at now: Date) -> Bool {
        guard let lastHeartRateAt else { return true }
        return now.timeIntervalSince(lastHeartRateAt) > Double(settings.staleHeartRateSeconds)
    }

    /// Seconds remaining before auto-stop triggers after the bike computer disconnected.
    public func disconnectSecondsRemaining(at now: Date) -> Int? {
        guard isBridgeActive,
              settings.autoStopOnDisconnect,
              let disconnectedSince
        else {
            return nil
        }
        let elapsed = now.timeIntervalSince(disconnectedSince)
        return max(0, Int(ceil(Double(settings.disconnectGraceSeconds) - elapsed)))
    }

    /// Computes the current high-level pipeline stage for UI presentation.
    public func pipelineStage(at now: Date) -> BridgePipelineStage {
        if bluetoothState == .poweredOff || bluetoothState == .unauthorized || bluetoothState == .unsupported {
            return .bluetoothUnavailable(bluetoothState)
        }
        guard isBridgeActive else {
            return .idle
        }
        if subscribedCentralCount > 0 {
            return .streaming
        }
        if disconnectedSince != nil {
            return .reconnecting(secondsRemaining: disconnectSecondsRemaining(at: now))
        }
        if watchState == .running {
            return .waitingForBikeComputer
        }
        return .startingWatch
    }

    /// Current heart rate measurement ready to transmit on 0x2A37 at `now`.
    public func currentMeasurement(at now: Date) -> HeartRateMeasurement {
        if let lastBPM, lastBPM > 0, !isHeartRateStale(at: now) {
            let contact: SensorContactStatus = lastSensorContact ? .supportedDetected : .supportedNotDetected
            let clamped = UInt16(max(0, min(Int(UInt16.max), lastBPM)))
            return HeartRateMeasurement(bpm: clamped, sensorContact: contact)
        }
        return HeartRateMeasurement(bpm: 0, sensorContact: .supportedNotDetected)
    }

    public mutating func updateSettings(_ newSettings: PulsrSettings) -> [BridgeEffect] {
        let normalized = newSettings.normalized()
        let nameChanged = normalized.advertisedName != settings.advertisedName
        let watchConfigChanged = normalized.watchConfiguration != settings.watchConfiguration
        settings = normalized

        var effects: [BridgeEffect] = []
        if !settings.autoStopOnDisconnect {
            disconnectedSince = nil
        }
        if isBridgeActive && isAdvertising && nameChanged && bluetoothState == .poweredOn {
            effects.append(.startAdvertising(name: settings.advertisedName))
        }
        if isBridgeActive && isMirroringConnected && watchConfigChanged {
            effects.append(.sendWatchCommand(.configure(settings.watchConfiguration)))
        }
        return effects
    }

    /// Starts the bridge from the iPhone (1-tap start or auto-start on launch).
    public mutating func startBridge(now: Date) -> [BridgeEffect] {
        lastError = nil
        let wasActive = isBridgeActive
        isBridgeActive = true
        disconnectedSince = nil

        if !wasActive {
            hasConnectedCentralInSession = subscribedCentralCount > 0
            if watchState == .idle || watchState == .ended || watchState == .failed {
                watchState = .starting
            }
        }

        var effects: [BridgeEffect] = []
        if bluetoothState == .poweredOn && !isAdvertising {
            isAdvertising = true
            effects.append(.startAdvertising(name: settings.advertisedName))
        }
        if !isMirroringConnected || watchState == .idle || watchState == .starting || watchState == .ended || watchState == .failed {
            effects.append(.launchWatchApp(settings.locationMode))
        }
        return effects
    }

    /// Stops the bridge manually (or from Shortcut / Watch).
    public mutating func stopBridge(saveWorkout: Bool? = nil) -> [BridgeEffect] {
        let shouldSave = saveWorkout ?? (settings.workoutMode == .saveWorkout)
        var effects: [BridgeEffect] = []
        if isMirroringConnected || watchState == .running || watchState == .starting || watchState == .paused {
            effects.append(.sendWatchCommand(.stop(saveWorkout: shouldSave)))
        }
        if isAdvertising {
            isAdvertising = false
            effects.append(.stopAdvertising)
        }
        resetSessionState()
        return effects
    }

    public mutating func bluetoothStateChanged(_ state: BluetoothAvailability) -> [BridgeEffect] {
        bluetoothState = state
        var effects: [BridgeEffect] = []
        if state == .poweredOn {
            if isBridgeActive && !isAdvertising {
                isAdvertising = true
                effects.append(.startAdvertising(name: settings.advertisedName))
            }
        } else {
            isAdvertising = false
        }
        return effects
    }

    /// Called when CoreBluetooth restores a peripheral manager state after background relaunch.
    public mutating func peripheralRestored(isAdvertising restoredAdvertising: Bool, subscribedCount: Int, now: Date) {
        isAdvertising = restoredAdvertising
        if restoredAdvertising || subscribedCount > 0 {
            isBridgeActive = true
        }
        subscribedCentralCount = max(0, subscribedCount)
        if subscribedCount > 0 {
            hasConnectedCentralInSession = true
            disconnectedSince = nil
        }
        _ = now
    }

    /// Called whenever `workoutSessionMirroringStartHandler` delivers a primary/reconnected mirrored session.
    public mutating func mirroringSessionAttached(sessionID: String?, now: Date) -> [BridgeEffect] {
        let isNewSession = sessionID != nil && sessionID != watchSessionID
        if let sessionID {
            watchSessionID = sessionID
        }
        isMirroringConnected = true
        lastError = nil

        var effects: [BridgeEffect] = []
        if !isBridgeActive {
            // Started directly from Apple Watch: automatically activate the iPhone BLE bridge.
            isBridgeActive = true
            hasConnectedCentralInSession = subscribedCentralCount > 0
            disconnectedSince = nil
        } else if isNewSession {
            // Reconnected with a fresh watch session; keep BLE state intact.
            disconnectedSince = subscribedCentralCount > 0 ? nil : disconnectedSince
        }

        if watchState == .idle || watchState == .ended || watchState == .failed {
            watchState = .running
        }
        if bluetoothState == .poweredOn && !isAdvertising {
            isAdvertising = true
            effects.append(.startAdvertising(name: settings.advertisedName))
        }
        effects.append(.sendWatchCommand(.configure(settings.watchConfiguration)))
        _ = now
        return effects
    }

    public mutating func mirroringSessionDisconnected(error: String? = nil) -> [BridgeEffect] {
        isMirroringConnected = false
        if let error, !error.isEmpty {
            lastError = error
        }
        return []
    }

    /// Handles a decoded message received from Apple Watch over Workout Mirroring.
    public mutating func receiveWatchMessage(_ message: PulsrMessage, now: Date) -> [BridgeEffect] {
        var effects: [BridgeEffect] = []
        switch message {
        case .telemetry(let telemetry):
            watchSessionID = telemetry.sessionID
            isMirroringConnected = true
            watchState = telemetry.workoutState
            lastSensorContact = telemetry.sensorContact
            if telemetry.bpm > 0 {
                lastBPM = telemetry.bpm
                lastHeartRateAt = now
            }

            if let battery = telemetry.watchBatteryPercent, battery != watchBatteryPercent {
                watchBatteryPercent = battery
                effects.append(.publishBatteryLevel(battery))
            }

            if !isBridgeActive && (telemetry.workoutState == .running || telemetry.workoutState == .starting) {
                isBridgeActive = true
                hasConnectedCentralInSession = subscribedCentralCount > 0
            }
            if isBridgeActive && bluetoothState == .poweredOn && !isAdvertising {
                isAdvertising = true
                effects.append(.startAdvertising(name: settings.advertisedName))
            }
            if subscribedCentralCount > 0 {
                effects.append(.publishHeartRate(currentMeasurement(at: now)))
            }

        case .status(let update):
            watchSessionID = update.sessionID
            watchState = update.workoutState
            if let detail = update.detail, update.workoutState == .failed {
                lastError = detail
            }
            if let battery = update.watchBatteryPercent, battery != watchBatteryPercent {
                watchBatteryPercent = battery
                effects.append(.publishBatteryLevel(battery))
            }

            switch update.workoutState {
            case .running, .starting:
                isMirroringConnected = true
                if !isBridgeActive {
                    isBridgeActive = true
                    hasConnectedCentralInSession = subscribedCentralCount > 0
                }
                if bluetoothState == .poweredOn && !isAdvertising {
                    isAdvertising = true
                    effects.append(.startAdvertising(name: settings.advertisedName))
                }
            case .ended:
                if isAdvertising {
                    isAdvertising = false
                    effects.append(.stopAdvertising)
                }
                resetSessionState()
            case .failed:
                isMirroringConnected = false
            case .idle, .paused, .stopping:
                break
            }

        case .command:
            break
        }
        return effects
    }

    public mutating func centralSubscribed(totalCount: Int, now: Date) -> [BridgeEffect] {
        let previous = subscribedCentralCount
        subscribedCentralCount = max(1, totalCount)
        hasConnectedCentralInSession = true
        disconnectedSince = nil

        var effects: [BridgeEffect] = []
        if previous == 0 {
            effects.append(.notifyBikeComputerConnected)
        }
        if isBridgeActive {
            effects.append(.publishHeartRate(currentMeasurement(at: now)))
            if let battery = watchBatteryPercent {
                effects.append(.publishBatteryLevel(battery))
            }
        }
        return effects
    }

    public mutating func centralUnsubscribed(totalCount: Int, now: Date) -> [BridgeEffect] {
        subscribedCentralCount = max(0, totalCount)
        if subscribedCentralCount == 0 && isBridgeActive && hasConnectedCentralInSession && settings.autoStopOnDisconnect {
            if disconnectedSince == nil {
                disconnectedSince = now
            }
        }
        return []
    }

    /// 1-Hz heartbeat tick: sends BLE keep-alive updates to subscribed bike computers and checks auto-stop timeout.
    public mutating func tick(now: Date) -> [BridgeEffect] {
        guard isBridgeActive else { return [] }
        var effects: [BridgeEffect] = []

        if subscribedCentralCount > 0 {
            effects.append(.publishHeartRate(currentMeasurement(at: now)))
        }

        if settings.autoStopOnDisconnect,
           subscribedCentralCount == 0,
           let disconnectedSince,
           now.timeIntervalSince(disconnectedSince) >= Double(settings.disconnectGraceSeconds)
        {
            let shouldSave = settings.workoutMode == .saveWorkout
            effects.append(.autoStopTriggered)
            effects.append(.sendWatchCommand(.stop(saveWorkout: shouldSave)))
            if isAdvertising {
                isAdvertising = false
                effects.append(.stopAdvertising)
            }
            resetSessionState()
        }

        return effects
    }

    public mutating func watchLaunchFailed(_ message: String) {
        lastError = message
        if watchState == .starting {
            watchState = .failed
        }
    }

    private mutating func resetSessionState() {
        isBridgeActive = false
        watchState = .idle
        watchSessionID = nil
        isMirroringConnected = false
        lastBPM = nil
        lastHeartRateAt = nil
        lastSensorContact = false
        hasConnectedCentralInSession = false
        disconnectedSince = nil
    }
}
