import Foundation
import XCTest

final class HeartRateZoneTests: XCTestCase {
    private let measured = HealthZoneData(restingHeartRate: 48, observedMaxHeartRate: 150)

    private func appleZones(_ source: HeartRateZoneSource) throws -> HeartRateZoneProfile {
        try XCTUnwrap(HeartRateZoneProfile(source: source, lowerBounds: [115, 125, 135, 145]))
    }

    func testMaxHeartRateFallbackKeepsPreviousZones() {
        let profile = HeartRateZoneProfile(maxHeartRate: 190)
        XCTAssertEqual(profile.lowerBounds, [114, 133, 152, 171])
        for (bpm, number) in [(0, 1), (105, 1), (113, 1), (114, 2), (125, 2), (145, 3), (162, 4), (170, 4), (171, 5), (250, 5)] {
            XCTAssertEqual(profile.zone(for: bpm).number, number, "\(bpm) bpm")
        }
    }

    func testMeasuredDataUsesHeartRateReserve() {
        let profile = PulsrSettings(healthZoneData: measured).activeZoneProfile
        XCTAssertEqual(profile.source, .heartRateReserve)
        XCTAssertEqual(profile.lowerBounds, [110, 120, 130, 140])
        XCTAssertEqual(profile.zone(for: 109).number, 1)
        XCTAssertEqual(profile.zone(for: 110).number, 2)
        XCTAssertEqual(profile.zone(for: 125).number, 3)
        XCTAssertEqual(profile.zone(for: 140).number, 5)
    }

    func testZoneRangesAreContiguous() {
        let zones = HeartRateZoneProfile(maxHeartRate: 190).zones
        XCTAssertEqual(zones.map(\.rangeText), [
            "bis 113 BPM", "114–132 BPM", "133–151 BPM", "152–170 BPM", "ab 171 BPM",
        ])
        XCTAssertEqual(zones.map(\.level), [1, 2, 3, 4, 5])
    }

    func testOtherZoneCountsSpanTheWholeEffortScale() throws {
        for count in [2, 3, 4, 6, 7, 8] {
            let bounds = (1..<count).map { 90 + $0 * 10 }
            let zones = try XCTUnwrap(HeartRateZoneProfile(source: .appleUser, lowerBounds: bounds)).zones
            XCTAssertEqual(zones.map(\.number), Array(1...count))
            XCTAssertEqual(zones.first?.level, 1)
            XCTAssertEqual(zones.last?.level, 5)
            XCTAssertEqual(zones.map(\.level), zones.map(\.level).sorted())
        }
    }

    func testRejectsInvalidBoundaries() {
        for bounds in [[], [120, 120], [130, 120], [10, 120], [120, 300]] {
            XCTAssertNil(HeartRateZoneProfile(source: .manual, lowerBounds: bounds), "\(bounds)")
        }
    }

    func testSourcePriority() throws {
        var settings = PulsrSettings(
            zoneMode: .manual,
            manualZoneLowerBounds: [100, 110, 120, 130],
            healthZoneData: measured
        )
        settings.healthZoneData.appleZones = try appleZones(.appleUser)
        XCTAssertEqual(settings.activeZoneProfile.source, .manual)
        XCTAssertEqual(settings.activeZoneProfile.lowerBounds, [100, 110, 120, 130])

        settings.zoneMode = .automatic
        XCTAssertEqual(settings.activeZoneProfile.source, .appleUser)

        settings.healthZoneData.appleZones = try appleZones(.appleSystem)
        XCTAssertEqual(settings.activeZoneProfile.source, .heartRateReserve)

        settings.healthZoneData.restingHeartRate = nil
        XCTAssertEqual(settings.activeZoneProfile.source, .appleSystem)

        settings.healthZoneData.appleZones = nil
        XCTAssertEqual(settings.activeZoneProfile, HeartRateZoneProfile(maxHeartRate: 190))
    }

    func testCustomMaximumReplacesObservedMaximum() throws {
        var settings = PulsrSettings(maxHeartRate: 160, usesCustomMaxHeartRate: true, healthZoneData: measured)
        settings.healthZoneData.appleZones = try appleZones(.appleSystem)
        XCTAssertEqual(settings.activeZoneProfile, HeartRateZoneProfile(restingHeartRate: 48, maxHeartRate: 160))

        settings.healthZoneData.restingHeartRate = nil
        XCTAssertEqual(settings.activeZoneProfile, HeartRateZoneProfile(maxHeartRate: 160))
    }

    func testInvalidManualZonesFallBackToAutomatic() {
        let settings = PulsrSettings(zoneMode: .manual, manualZoneLowerBounds: [130, 120], healthZoneData: measured)
        XCTAssertEqual(settings.activeZoneProfile.source, .heartRateReserve)
    }

    func testRestingHeartRateIsMedianOfPlausibleDays() {
        XCTAssertEqual(HealthZoneData.restingHeartRate(fromDailyValues: [47, 48, 48, 49, 95]), 48)
        XCTAssertEqual(HealthZoneData.restingHeartRate(fromDailyValues: [46, 48, 50, 52, 49, 47]), 49)
        XCTAssertNil(HealthZoneData.restingHeartRate(fromDailyValues: [47, 48, 48, 49]))
        XCTAssertNil(HealthZoneData.restingHeartRate(fromDailyValues: [47, 48, 48, 49, 5]))
    }

    func testMaximumIgnoresSpikes() {
        let days = Array(repeating: 110.0, count: 12) + [150, 149, 150]
        XCTAssertEqual(HealthZoneData.maxHeartRate(fromDailyMaxima: days), 149)
        XCTAssertEqual(HealthZoneData.maxHeartRate(fromDailyMaxima: days + [205]), 150)
        XCTAssertEqual(HealthZoneData.maxHeartRate(fromDailyMaxima: days + [205, 198]), 150)
        XCTAssertEqual(HealthZoneData.maxHeartRate(fromDailyMaxima: days + [240, 240, 240]), 149)
    }

    func testInsufficientHistoryGivesNoMaximum() {
        XCTAssertNil(HealthZoneData.maxHeartRate(fromDailyMaxima: []))
        XCTAssertNil(HealthZoneData.maxHeartRate(fromDailyMaxima: Array(repeating: 150, count: 13)))
        XCTAssertNil(HealthZoneData.maxHeartRate(fromDailyMaxima: Array(repeating: 90, count: 30)))
    }

    func testOnlySuccessfulEmptyQueryClearsPreviousValue() async {
        let failed = await HealthZoneData.refreshed(60) { throw URLError(.unknown) }
        XCTAssertEqual(failed, 60)
        let empty = await HealthZoneData.refreshed(60) { nil }
        XCTAssertNil(empty)
        let updated = await HealthZoneData.refreshed(60) { 58 }
        XCTAssertEqual(updated, 58)
    }

    func testHistoryWithoutEffortIsNotUsed() {
        let settings = PulsrSettings(healthZoneData: HealthZoneData(restingHeartRate: 55, observedMaxHeartRate: 110))
        XCTAssertEqual(settings.activeZoneProfile.source, .maxHeartRate)
    }
}
