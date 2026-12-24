import Foundation
import HealthKit
import OSLog

/// Reads resting pulse, recent peaks and Apple's workout zones from Apple Health.
struct HeartRateZoneReader {
    static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.heartRate),
        HKQuantityType(.restingHeartRate),
    ]

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    let healthStore: HKHealthStore
    private let logger = Logger(subsystem: "dev.rudek.pulsr", category: "HeartRateZones")

    init(healthStore: HKHealthStore) {
        self.healthStore = healthStore
    }

    func read(keeping previous: HealthZoneData) async -> HealthZoneData {
        async let resting = value(keeping: previous.restingHeartRate) {
            HealthZoneData.restingHeartRate(fromDailyValues: try await dailyValues(
                .restingHeartRate,
                options: .discreteAverage,
                days: HealthZoneData.restingWindowDays
            ) { $0.averageQuantity() })
        }
        async let maximum = value(keeping: previous.observedMaxHeartRate) {
            HealthZoneData.maxHeartRate(fromDailyMaxima: try await dailyValues(
                .heartRate,
                options: .discreteMax,
                days: HealthZoneData.maxWindowDays
            ) { $0.maximumQuantity() })
        }
        async let apple = value(keeping: previous.appleZones) { try await appleZones() }
        return await HealthZoneData(
            restingHeartRate: resting,
            observedMaxHeartRate: maximum,
            appleZones: apple
        )
    }

    private func value<T>(keeping previous: T?, _ query: () async throws -> T?) async -> T? {
        await HealthZoneData.refreshed(previous) {
            do {
                return try await query()
            } catch let error as HKError where error.code == .errorNoData {
                return nil
            } catch {
                logger.warning("Zone data query failed: \(error.localizedDescription, privacy: .public)")
                throw error
            }
        }
    }

    private func dailyValues(
        _ identifier: HKQuantityTypeIdentifier,
        options: HKStatisticsOptions,
        days: Int,
        quantity: (HKStatistics) -> HKQuantity?
    ) async throws -> [Double] {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -days, to: today) else { return [] }
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(identifier),
                predicate: HKQuery.predicateForSamples(withStart: start, end: now)
            ),
            options: options,
            anchorDate: today,
            intervalComponents: DateComponents(day: 1)
        )
        return try await descriptor.result(for: healthStore).statistics().compactMap {
            quantity($0)?.doubleValue(for: Self.bpm)
        }
    }

    private func appleZones() async throws -> HeartRateZoneProfile? {
        guard let configuration = try await healthStore.preferredWorkoutZoneConfiguration(for: HKQuantityType(.heartRate))
        else {
            return nil
        }
        return HeartRateZoneProfile(
            source: configuration.source == .user ? .appleUser : .appleSystem,
            lowerBounds: configuration.zones
                .sorted { $0.index < $1.index }
                .dropFirst()
                .compactMap { $0.minimum.map { Int($0.doubleValue(for: Self.bpm).rounded(.up)) } }
        )
    }
}
