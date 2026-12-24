import Foundation

public enum PulsrConstants {
    public static let appGroupID = "group.dev.rudek.pulsr"
    public static let restoreIdentifier = "dev.rudek.pulsr.ble.peripheral"
    public static let defaultAdvertisedName = "Pulsr HR"
    public static let settingsKey = "pulsr.settings.v1"
    public static let defaultMaxHeartRate = 190
}

public enum HeartRateZoneMode: String, Codable, Sendable, CaseIterable, Equatable {
    case automatic
    case manual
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
    /// `true` when `maxHeartRate` was set by the user and replaces the maximum observed in Apple Health.
    public var usesCustomMaxHeartRate: Bool
    public var zoneMode: HeartRateZoneMode
    public var manualZoneLowerBounds: [Int]
    /// Cached on iPhone so zones are available before Apple Health answers.
    public var healthZoneData: HealthZoneData
    /// Only set on Apple Watch: the profile received from iPhone.
    public var syncedZoneProfile: HeartRateZoneProfile?

    public init(
        autoStartOnLaunch: Bool = true,
        workoutMode: PulsrWorkoutMode = .discardSensorOnly,
        locationMode: PulsrLocationMode = .indoor,
        autoStopOnDisconnect: Bool = true,
        disconnectGraceSeconds: Int = 180,
        staleHeartRateSeconds: Int = 15,
        maxHeartRate: Int = PulsrConstants.defaultMaxHeartRate,
        advertisedName: String = PulsrConstants.defaultAdvertisedName,
        keepScreenAwakeWhileWaiting: Bool = true,
        usesCustomMaxHeartRate: Bool = false,
        zoneMode: HeartRateZoneMode = .automatic,
        manualZoneLowerBounds: [Int] = [],
        healthZoneData: HealthZoneData = HealthZoneData(),
        syncedZoneProfile: HeartRateZoneProfile? = nil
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
        self.usesCustomMaxHeartRate = usesCustomMaxHeartRate
        self.zoneMode = zoneMode
        self.manualZoneLowerBounds = manualZoneLowerBounds
        self.healthZoneData = healthZoneData
        self.syncedZoneProfile = syncedZoneProfile
    }

    /// Missing or unreadable keys fall back to their default so that no update resets the other settings.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let base = PulsrSettings()
        let maxHeartRate = value(.maxHeartRate, base.maxHeartRate)
        self.init(
            autoStartOnLaunch: value(.autoStartOnLaunch, base.autoStartOnLaunch),
            workoutMode: value(.workoutMode, base.workoutMode),
            locationMode: value(.locationMode, base.locationMode),
            autoStopOnDisconnect: value(.autoStopOnDisconnect, base.autoStopOnDisconnect),
            disconnectGraceSeconds: value(.disconnectGraceSeconds, base.disconnectGraceSeconds),
            staleHeartRateSeconds: value(.staleHeartRateSeconds, base.staleHeartRateSeconds),
            maxHeartRate: maxHeartRate,
            advertisedName: value(.advertisedName, base.advertisedName),
            keepScreenAwakeWhileWaiting: value(.keepScreenAwakeWhileWaiting, base.keepScreenAwakeWhileWaiting),
            usesCustomMaxHeartRate: value(
                .usesCustomMaxHeartRate,
                maxHeartRate != PulsrConstants.defaultMaxHeartRate
            ),
            zoneMode: value(.zoneMode, base.zoneMode),
            manualZoneLowerBounds: value(.manualZoneLowerBounds, base.manualZoneLowerBounds),
            healthZoneData: value(.healthZoneData, base.healthZoneData),
            syncedZoneProfile: value(.syncedZoneProfile, base.syncedZoneProfile)
        )
    }

    public static let `default` = PulsrSettings()

    public var watchConfiguration: WatchConfigurationSnapshot {
        WatchConfigurationSnapshot(
            workoutMode: workoutMode,
            locationMode: locationMode,
            zoneProfile: activeZoneProfile,
            autoStopOnDisconnect: autoStopOnDisconnect,
            disconnectGraceSeconds: disconnectGraceSeconds,
            advertisedName: advertisedName
        )
    }

    public mutating func apply(_ configuration: WatchConfigurationSnapshot) {
        workoutMode = configuration.workoutMode
        locationMode = configuration.locationMode
        if let zoneProfile = configuration.zoneProfile {
            syncedZoneProfile = zoneProfile
        }
        autoStopOnDisconnect = configuration.autoStopOnDisconnect ?? autoStopOnDisconnect
        disconnectGraceSeconds = configuration.disconnectGraceSeconds ?? disconnectGraceSeconds
        advertisedName = configuration.advertisedName ?? advertisedName
    }

    /// Maximum used for zones by heart rate reserve.
    public var effectiveMaxHeartRate: Int? {
        usesCustomMaxHeartRate ? maxHeartRate : healthZoneData.observedMaxHeartRate
    }

    public var activeZoneProfile: HeartRateZoneProfile {
        if let syncedZoneProfile { return syncedZoneProfile }
        if zoneMode == .manual,
           let manual = HeartRateZoneProfile(source: .manual, lowerBounds: manualZoneLowerBounds) {
            return manual
        }
        return automaticZoneProfile
    }

    /// Apple's system zones rank below the user's own data because they are age-based, which can
    /// overestimate the maximum. A maximum the user typed in also outranks them.
    public var automaticZoneProfile: HeartRateZoneProfile {
        if let apple = healthZoneData.appleZones, apple.source == .appleUser { return apple }
        if let resting = healthZoneData.restingHeartRate,
           let maximum = effectiveMaxHeartRate,
           let reserve = HeartRateZoneProfile(restingHeartRate: resting, maxHeartRate: maximum) {
            return reserve
        }
        if !usesCustomMaxHeartRate, let apple = healthZoneData.appleZones { return apple }
        return HeartRateZoneProfile(maxHeartRate: maxHeartRate)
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
