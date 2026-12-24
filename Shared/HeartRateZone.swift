import Foundation

/// One heart rate zone of a `HeartRateZoneProfile`.
public struct HeartRateZone: Sendable, Equatable {
    /// 1-based position within the profile.
    public let number: Int
    /// Effort from 1 (recovery) to 5 (peak), independent of how many zones the profile has.
    public let level: Int
    /// First bpm of the zone, `nil` for the lowest zone.
    public let lowerBound: Int?
    /// Last bpm of the zone, `nil` for the highest zone.
    public let upperBound: Int?

    public var code: String { "Z\(number)" }

    public var name: String {
        switch level {
        case 1: "Regeneration"
        case 2: "Grundlage"
        case 3: "Tempo"
        case 4: "Schwelle"
        default: "Spitzenbereich"
        }
    }

    public var rangeText: String {
        switch (lowerBound, upperBound) {
        case (let lower?, let upper?): "\(lower)–\(upper) BPM"
        case (let lower?, nil): "ab \(lower) BPM"
        case (nil, let upper?): "bis \(upper) BPM"
        case (nil, nil): ""
        }
    }
}

public enum HeartRateZoneSource: String, Codable, Sendable, Equatable {
    case manual
    case appleUser
    case heartRateReserve
    case appleSystem
    case maxHeartRate
}

/// Zone boundaries in bpm together with where they came from. Always has at least two zones.
public struct HeartRateZoneProfile: Codable, Sendable, Equatable {
    public static let plausibleBounds = 30...250
    /// Lower limits of zones 2 to 5 in percent, of the reserve or of the maximum.
    static let zonePercents = [60, 70, 80, 90]

    public let source: HeartRateZoneSource
    /// First bpm of zone 2, zone 3 and so on, strictly increasing.
    public let lowerBounds: [Int]

    /// Returns `nil` when the boundaries are empty, unordered or implausible.
    public init?(source: HeartRateZoneSource, lowerBounds: [Int]) {
        guard !lowerBounds.isEmpty,
              lowerBounds.allSatisfy(Self.plausibleBounds.contains),
              zip(lowerBounds, lowerBounds.dropFirst()).allSatisfy({ $0 < $1 })
        else {
            return nil
        }
        self.source = source
        self.lowerBounds = lowerBounds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let source = try container.decode(HeartRateZoneSource.self, forKey: .source)
        let lowerBounds = try container.decode([Int].self, forKey: .lowerBounds)
        guard let profile = HeartRateZoneProfile(source: source, lowerBounds: lowerBounds) else {
            throw DecodingError.dataCorruptedError(
                forKey: .lowerBounds,
                in: container,
                debugDescription: "Invalid zone boundaries"
            )
        }
        self = profile
    }

    /// Percent of maximum heart rate.
    public init(maxHeartRate: Int) {
        let clamped = max(120, min(230, maxHeartRate))
        source = .maxHeartRate
        lowerBounds = Self.zonePercents.map { Self.percent($0, of: clamped) }
    }

    /// Karvonen: resting heart rate plus a percentage of the heart rate reserve.
    public init?(restingHeartRate: Int, maxHeartRate: Int) {
        let reserve = maxHeartRate - restingHeartRate
        guard reserve >= HealthZoneData.minimumReserve else { return nil }
        self.init(
            source: .heartRateReserve,
            lowerBounds: Self.zonePercents.map { restingHeartRate + Self.percent($0, of: reserve) }
        )
    }

    public var zones: [HeartRateZone] {
        (0...lowerBounds.count).map { index in
            HeartRateZone(
                number: index + 1,
                level: 1 + (index * 4 + lowerBounds.count / 2) / lowerBounds.count,
                lowerBound: index == 0 ? nil : lowerBounds[index - 1],
                upperBound: index == lowerBounds.count ? nil : lowerBounds[index] - 1
            )
        }
    }

    public func zone(for bpm: Int) -> HeartRateZone {
        zones[lowerBounds.count { $0 <= bpm }]
    }

    /// First whole bpm that reaches the given percentage.
    private static func percent(_ percent: Int, of value: Int) -> Int {
        (value * percent + 99) / 100
    }
}
