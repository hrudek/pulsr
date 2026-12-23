import Foundation

public enum PulsrConstants {
    public static let appGroupID = "group.dev.rudek.pulsr"
    public static let restoreIdentifier = "dev.rudek.pulsr.ble.peripheral"
    public static let defaultAdvertisedName = "Pulsr HR"
    public static let settingsKey = "pulsr.settings.v1"
}

/// User-configurable bridge and watch workout settings.
public struct PulsrSettings: Codable, Sendable, Equatable {
    public var autoStartOnLaunch: Bool
    public var workoutMode: PulsrWorkoutMode
    public var locationMode: PulsrLocationMode
    public var autoStopOnDisconnect: Bool
    public var disconnectGraceSeconds: Int
    public var staleHeartRateSeconds: Int
    public var maxHeartRate: Int
    public var advertisedName: String
    public var keepScreenAwakeWhileWaiting: Bool

    public init(
        autoStartOnLaunch: Bool = true,
        workoutMode: PulsrWorkoutMode = .discardSensorOnly,
        locationMode: PulsrLocationMode = .indoor,
        autoStopOnDisconnect: Bool = true,
        disconnectGraceSeconds: Int = 180,
        staleHeartRateSeconds: Int = 15,
        maxHeartRate: Int = 190,
        advertisedName: String = PulsrConstants.defaultAdvertisedName,
        keepScreenAwakeWhileWaiting: Bool = true
    ) {
        self.autoStartOnLaunch = autoStartOnLaunch
        self.workoutMode = workoutMode
        self.locationMode = locationMode
        self.autoStopOnDisconnect = autoStopOnDisconnect
        self.disconnectGraceSeconds = disconnectGraceSeconds
        self.staleHeartRateSeconds = staleHeartRateSeconds
        self.maxHeartRate = maxHeartRate
        self.advertisedName = advertisedName
        self.keepScreenAwakeWhileWaiting = keepScreenAwakeWhileWaiting
    }

    public static let `default` = PulsrSettings()

    public var watchConfiguration: WatchConfigurationSnapshot {
        WatchConfigurationSnapshot(workoutMode: workoutMode, locationMode: locationMode)
    }

    /// Returns a sanitized copy with values clamped into safe operational bounds.
    public func normalized() -> PulsrSettings {
        var copy = self
        copy.disconnectGraceSeconds = max(30, min(1800, disconnectGraceSeconds))
        copy.staleHeartRateSeconds = max(5, min(60, staleHeartRateSeconds))
        copy.maxHeartRate = max(120, min(230, maxHeartRate))
        let trimmed = advertisedName.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.advertisedName = trimmed.isEmpty ? PulsrConstants.defaultAdvertisedName : String(trimmed.prefix(20))
        return copy
    }

    public static func load(from defaults: UserDefaults) -> PulsrSettings {
        guard let data = defaults.data(forKey: PulsrConstants.settingsKey),
              let decoded = try? JSONDecoder().decode(PulsrSettings.self, from: data)
        else {
            return .default
        }
        return decoded.normalized()
    }

    public func save(to defaults: UserDefaults) {
        let clean = normalized()
        if let data = try? JSONEncoder().encode(clean) {
            defaults.set(data, forKey: PulsrConstants.settingsKey)
        }
    }
}
