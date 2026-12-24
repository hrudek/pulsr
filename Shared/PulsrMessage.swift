import Foundation

/// Lifecycle state of the Apple Watch heart rate sensor workout session.
public enum PulsrWatchState: String, Codable, Sendable, Equatable {
    case idle
    case starting
    case running
    case paused
    case stopping
    case ended
    case failed
}

/// Controls whether the Watch workout session is discarded (sensor-only) or saved to Apple Health.
public enum PulsrWorkoutMode: String, Codable, Sendable, CaseIterable, Equatable {
    case discardSensorOnly
    case saveWorkout
}

/// Controls whether the Watch workout uses indoor (no Watch GPS, best battery) or outdoor mode.
public enum PulsrLocationMode: String, Codable, Sendable, CaseIterable, Equatable {
    case indoor
    case outdoor
}

/// Telemetry packet sent from Apple Watch to iPhone over Workout Mirroring.
public struct HeartRateTelemetry: Codable, Sendable, Equatable {
    public let bpm: Int
    public let timestamp: TimeInterval
    public let sensorContact: Bool
    public let watchBatteryPercent: Int?
    public let workoutState: PulsrWatchState
    public let sessionID: String

    public init(
        bpm: Int,
        timestamp: TimeInterval,
        sensorContact: Bool,
        watchBatteryPercent: Int?,
        workoutState: PulsrWatchState,
        sessionID: String
    ) {
        self.bpm = bpm
        self.timestamp = timestamp
        self.sensorContact = sensorContact
        self.watchBatteryPercent = watchBatteryPercent
        self.workoutState = workoutState
        self.sessionID = sessionID
    }
}

/// Watch lifecycle / battery update without a new HR sample.
public struct WatchStatusUpdate: Codable, Sendable, Equatable {
    public let workoutState: PulsrWatchState
    public let watchBatteryPercent: Int?
    public let detail: String?
    public let sessionID: String

    public init(
        workoutState: PulsrWatchState,
        watchBatteryPercent: Int?,
        detail: String? = nil,
        sessionID: String
    ) {
        self.workoutState = workoutState
        self.watchBatteryPercent = watchBatteryPercent
        self.detail = detail
        self.sessionID = sessionID
    }
}

/// Settings subset synchronized from iPhone to Apple Watch.
public struct WatchConfigurationSnapshot: Codable, Sendable, Equatable {
    public let workoutMode: PulsrWorkoutMode
    public let locationMode: PulsrLocationMode
    /// `nil` when the sending build does not know zones yet or uses a format this build cannot read.
    public let zoneProfile: HeartRateZoneProfile?
    /// `nil` when the sending build does not sync auto-stop yet. The Watch needs both values for its direct path.
    public let autoStopOnDisconnect: Bool?
    public let disconnectGraceSeconds: Int?
    /// `nil` when the sending build does not sync the sensor name yet.
    public let advertisedName: String?

    public init(
        workoutMode: PulsrWorkoutMode,
        locationMode: PulsrLocationMode,
        zoneProfile: HeartRateZoneProfile? = nil,
        autoStopOnDisconnect: Bool? = nil,
        disconnectGraceSeconds: Int? = nil,
        advertisedName: String? = nil
    ) {
        self.advertisedName = advertisedName
        self.autoStopOnDisconnect = autoStopOnDisconnect
        self.disconnectGraceSeconds = disconnectGraceSeconds
        self.workoutMode = workoutMode
        self.locationMode = locationMode
        self.zoneProfile = zoneProfile
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        workoutMode = try container.decode(PulsrWorkoutMode.self, forKey: .workoutMode)
        locationMode = try container.decode(PulsrLocationMode.self, forKey: .locationMode)
        zoneProfile = try? container.decodeIfPresent(HeartRateZoneProfile.self, forKey: .zoneProfile)
        autoStopOnDisconnect = try? container.decodeIfPresent(Bool.self, forKey: .autoStopOnDisconnect)
        disconnectGraceSeconds = try? container.decodeIfPresent(Int.self, forKey: .disconnectGraceSeconds)
        advertisedName = try? container.decodeIfPresent(String.self, forKey: .advertisedName)
    }

    /// Property-list form for `WCSession.updateApplicationContext`.
    public var applicationContext: [String: Any] {
        var context: [String: Any] = [
            "workoutMode": workoutMode.rawValue,
            "locationMode": locationMode.rawValue,
        ]
        if let zoneProfile, let data = try? JSONEncoder().encode(zoneProfile) {
            context["zoneProfile"] = data
        }
        context["autoStopOnDisconnect"] = autoStopOnDisconnect
        context["disconnectGraceSeconds"] = disconnectGraceSeconds
        context["advertisedName"] = advertisedName
        return context
    }

    public init?(applicationContext: [String: Any]) {
        guard let workoutMode = (applicationContext["workoutMode"] as? String).flatMap(PulsrWorkoutMode.init),
              let locationMode = (applicationContext["locationMode"] as? String).flatMap(PulsrLocationMode.init)
        else {
            return nil
        }
        self.init(
            workoutMode: workoutMode,
            locationMode: locationMode,
            zoneProfile: (applicationContext["zoneProfile"] as? Data).flatMap {
                try? JSONDecoder().decode(HeartRateZoneProfile.self, from: $0)
            },
            autoStopOnDisconnect: applicationContext["autoStopOnDisconnect"] as? Bool,
            disconnectGraceSeconds: applicationContext["disconnectGraceSeconds"] as? Int,
            advertisedName: applicationContext["advertisedName"] as? String
        )
    }
}

/// Commands sent from iPhone to Apple Watch.
public enum CompanionCommand: Codable, Sendable, Equatable {
    case stop(saveWorkout: Bool)
    case configure(WatchConfigurationSnapshot)
    case ping
}

/// Versioned wire envelope exchanged between PulsrWatch and Pulsr over Workout Mirroring.
public enum PulsrMessage: Sendable, Equatable {
    case telemetry(HeartRateTelemetry)
    case status(WatchStatusUpdate)
    case command(CompanionCommand)
}

private struct WireEnvelope: Codable {
    let v: Int
    let kind: String
    let telemetry: HeartRateTelemetry?
    let status: WatchStatusUpdate?
    let command: CompanionCommand?
}

public enum PulsrMessageCodec {
    public static let protocolVersion = 1

    public static func encode(_ message: PulsrMessage) throws -> Data {
        let envelope: WireEnvelope
        switch message {
        case .telemetry(let payload):
            envelope = WireEnvelope(v: protocolVersion, kind: "telemetry", telemetry: payload, status: nil, command: nil)
        case .status(let payload):
            envelope = WireEnvelope(v: protocolVersion, kind: "status", telemetry: nil, status: payload, command: nil)
        case .command(let payload):
            envelope = WireEnvelope(v: protocolVersion, kind: "command", telemetry: nil, status: nil, command: payload)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    public static func decode(_ data: Data) throws -> PulsrMessage {
        let envelope = try JSONDecoder().decode(WireEnvelope.self, from: data)
        guard envelope.v == protocolVersion else {
            throw PulsrCodecError.unsupportedVersion(envelope.v)
        }
        switch envelope.kind {
        case "telemetry":
            guard let payload = envelope.telemetry else { throw PulsrCodecError.missingPayload("telemetry") }
            return .telemetry(payload)
        case "status":
            guard let payload = envelope.status else { throw PulsrCodecError.missingPayload("status") }
            return .status(payload)
        case "command":
            guard let payload = envelope.command else { throw PulsrCodecError.missingPayload("command") }
            return .command(payload)
        default:
            throw PulsrCodecError.unknownKind(envelope.kind)
        }
    }
}

public enum PulsrCodecError: Error, Equatable, Sendable {
    case unsupportedVersion(Int)
    case unknownKind(String)
    case missingPayload(String)
}
