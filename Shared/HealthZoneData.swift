import Foundation

/// What the iPhone last learned from Apple Health about the user's heart rate zones.
public struct HealthZoneData: Codable, Sendable, Equatable {
    /// Resting pulse is stable, so four weeks with at least five measured days give a usable median.
    public static let restingWindowDays = 28
    public static let minimumRestingDays = 5
    public static let plausibleResting = 30...110

    /// Eight weeks include some hard efforts. The window is recent because the reachable maximum changes over time.
    public static let maxWindowDays = 56
    public static let minimumMaxDays = 14
    public static let plausibleMax = 100...220
    /// The estimate must be reached on this many days, which discards spikes on up to two days.
    public static let requiredPeakDays = 3

    /// A smaller gap between resting and maximum pulse means the history contains no real effort.
    public static let minimumReserve = 60

    public var restingHeartRate: Int?
    public var observedMaxHeartRate: Int?
    public var appleZones: HeartRateZoneProfile?

    public init(
        restingHeartRate: Int? = nil,
        observedMaxHeartRate: Int? = nil,
        appleZones: HeartRateZoneProfile? = nil
    ) {
        self.restingHeartRate = restingHeartRate
        self.observedMaxHeartRate = observedMaxHeartRate
        self.appleZones = appleZones
    }

    /// A failed query keeps the previous value. Only a successful query without a result clears it.
    public static func refreshed<T>(_ previous: T?, query: () async throws -> T?) async -> T? {
        do {
            return try await query()
        } catch {
            return previous
        }
    }

    /// Median of the daily resting heart rates.
    public static func restingHeartRate(fromDailyValues values: [Double]) -> Int? {
        let plausible = values
            .filter { Double(plausibleResting.lowerBound)...Double(plausibleResting.upperBound) ~= $0 }
            .sorted()
        guard plausible.count >= minimumRestingDays else { return nil }
        let middle = plausible.count / 2
        let median = plausible.count.isMultiple(of: 2)
            ? (plausible[middle - 1] + plausible[middle]) / 2
            : plausible[middle]
        return Int(median.rounded())
    }

    /// Highest heart rate reached on at least `requiredPeakDays` days.
    public static func maxHeartRate(fromDailyMaxima values: [Double]) -> Int? {
        let plausible = values
            .filter { Double(plausibleMax.lowerBound)...Double(plausibleMax.upperBound) ~= $0 }
            .sorted(by: >)
        guard values.count >= minimumMaxDays, plausible.count >= requiredPeakDays else { return nil }
        return Int(plausible[requiredPeakDays - 1].rounded())
    }
}
