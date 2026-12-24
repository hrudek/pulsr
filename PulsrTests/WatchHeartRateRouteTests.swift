import Foundation
import XCTest

final class WatchHeartRateRouteTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_766_500_000)
    private let settings = PulsrSettings(autoStopOnDisconnect: true, disconnectGraceSeconds: 180)

    private func makeDirect() -> WatchHeartRateRoute {
        var route = WatchHeartRateRoute()
        route.begin(origin: .watch, chosen: .direct)
        return route
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "WatchHeartRateRouteTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testPhoneLaunchAlwaysUsesPhonePath() {
        var route = WatchHeartRateRoute()
        route.begin(origin: .phone, chosen: .direct)
        XCTAssertEqual(route.active, .viaPhone)
        route.begin(origin: .watch, chosen: .direct)
        XCTAssertEqual(route.active, .direct)
    }

    func testFailureStopsBroadcastBeforeMirroring() {
        var route = makeDirect()
        XCTAssertEqual(
            route.broadcastChanged(to: .failed(.bluetoothUnsupported), now: t0),
            [.stopDirectBroadcast, .startMirroring]
        )
        XCTAssertEqual(route.active, .viaPhone)
        XCTAssertEqual(route.fallbackReason, .bluetoothUnsupported)
        XCTAssertEqual(route.broadcastChanged(to: .failed(.timedOut), now: t0), [])
    }

    func testPhoneStartDuringDirectSessionMovesItToPhoneOnce() {
        var route = makeDirect()
        XCTAssertEqual(route.phoneRequestedSession(), [.stopDirectBroadcast, .startMirroring])
        XCTAssertEqual(route.active, .viaPhone)
        XCTAssertNil(route.fallbackReason)
        XCTAssertEqual(route.phoneRequestedSession(), [])
    }

    func testBluetoothOffKeepsDirectPath() {
        var route = makeDirect()
        XCTAssertEqual(route.broadcastChanged(to: .bluetoothOff, now: t0), [])
        XCTAssertEqual(route.active, .direct)
    }

    func testAutoStopOnlyAfterConnectionAndGracePeriod() {
        var route = makeDirect()
        _ = route.broadcastChanged(to: .searching, now: t0)
        XCTAssertFalse(route.shouldAutoStop(at: t0.addingTimeInterval(3600), settings: settings))

        _ = route.broadcastChanged(to: .connected(subscribers: 1), now: t0)
        _ = route.broadcastChanged(to: .preparing, now: t0.addingTimeInterval(10))
        _ = route.broadcastChanged(to: .searching, now: t0.addingTimeInterval(20))
        XCTAssertFalse(route.shouldAutoStop(at: t0.addingTimeInterval(189), settings: settings))
        XCTAssertTrue(route.shouldAutoStop(at: t0.addingTimeInterval(190), settings: settings))
        XCTAssertFalse(route.shouldAutoStop(
            at: t0.addingTimeInterval(190),
            settings: PulsrSettings(autoStopOnDisconnect: false)
        ))

        _ = route.broadcastChanged(to: .connected(subscribers: 1), now: t0.addingTimeInterval(100))
        XCTAssertFalse(route.shouldAutoStop(at: t0.addingTimeInterval(3600), settings: settings))
    }

    func testAutoStopDoesNotApplyAfterMovingToPhone() {
        var route = makeDirect()
        _ = route.broadcastChanged(to: .connected(subscribers: 1), now: t0)
        _ = route.broadcastChanged(to: .searching, now: t0)
        _ = route.phoneRequestedSession()
        XCTAssertFalse(route.shouldAutoStop(at: t0.addingTimeInterval(3600), settings: settings))
    }

    func testChosenPathDefaultsToPhoneAndSurvivesSettingsSync() throws {
        let defaults = try makeDefaults()
        XCTAssertEqual(HeartRatePath.load(from: defaults), .viaPhone)
        HeartRatePath.direct.save(to: defaults)

        var watchSettings = PulsrSettings.load(from: defaults)
        watchSettings.apply(PulsrSettings(locationMode: .outdoor).watchConfiguration)
        watchSettings.save(to: defaults)
        XCTAssertEqual(HeartRatePath.load(from: defaults), .direct)
    }

    func testAutoStopSettingsReachWatchOnBothTransports() throws {
        let phone = PulsrSettings(autoStopOnDisconnect: false, disconnectGraceSeconds: 600)
        let context = phone.watchConfiguration.applicationContext
        let message = try PulsrMessageCodec.encode(.command(.configure(phone.watchConfiguration)))
        guard case .command(.configure(let viaMessage)) = try PulsrMessageCodec.decode(message) else {
            return XCTFail("Expected a configuration")
        }
        for configuration in [try XCTUnwrap(WatchConfigurationSnapshot(applicationContext: context)), viaMessage] {
            var watch = PulsrSettings()
            watch.apply(configuration)
            XCTAssertFalse(watch.autoStopOnDisconnect)
            XCTAssertEqual(watch.disconnectGraceSeconds, 600)
        }
    }

    func testConfigurationFromOlderPhoneKeepsAutoStopSettings() {
        var watch = PulsrSettings(autoStopOnDisconnect: false, disconnectGraceSeconds: 600)
        watch.apply(WatchConfigurationSnapshot(workoutMode: .saveWorkout, locationMode: .indoor))
        XCTAssertFalse(watch.autoStopOnDisconnect)
        XCTAssertEqual(watch.disconnectGraceSeconds, 600)
    }

    func testStalePulseIsSentAsNoContact() {
        let fresh = HeartRateMeasurement.current(bpm: 142, receivedAt: t0, now: t0.addingTimeInterval(15), staleAfter: 15)
        XCTAssertEqual(fresh, HeartRateMeasurement(bpm: 142))
        let stale = HeartRateMeasurement.current(bpm: 142, receivedAt: t0, now: t0.addingTimeInterval(16), staleAfter: 15)
        XCTAssertEqual(stale, HeartRateMeasurement(bpm: 0, sensorContact: .supportedNotDetected))
    }
}
