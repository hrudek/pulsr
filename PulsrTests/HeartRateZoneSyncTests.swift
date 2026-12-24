import Foundation
import XCTest

final class HeartRateZoneSyncTests: XCTestCase {
    private let phone = PulsrSettings(
        workoutMode: .saveWorkout,
        locationMode: .outdoor,
        healthZoneData: HealthZoneData(restingHeartRate: 48, observedMaxHeartRate: 150)
    )

    private func storedSettings(maxHeartRate: Int) -> Data {
        Data("""
        {"autoStartOnLaunch":false,"workoutMode":"saveWorkout","locationMode":"outdoor",\
        "autoStopOnDisconnect":false,"disconnectGraceSeconds":600,"staleHeartRateSeconds":30,\
        "maxHeartRate":\(maxHeartRate),"advertisedName":"Mein Sensor","keepScreenAwakeWhileWaiting":false}
        """.utf8)
    }

    func testSettingsFromPreviousBuildAreKept() throws {
        let decoded = try JSONDecoder().decode(PulsrSettings.self, from: storedSettings(maxHeartRate: 190))
        XCTAssertEqual(decoded, PulsrSettings(
            autoStartOnLaunch: false,
            workoutMode: .saveWorkout,
            locationMode: .outdoor,
            autoStopOnDisconnect: false,
            disconnectGraceSeconds: 600,
            staleHeartRateSeconds: 30,
            advertisedName: "Mein Sensor",
            keepScreenAwakeWhileWaiting: false
        ))
    }

    func testOnlyChangedMaximumFromPreviousBuildCountsAsCustom() throws {
        let decoded = try JSONDecoder().decode(PulsrSettings.self, from: storedSettings(maxHeartRate: 165))
        XCTAssertTrue(decoded.usesCustomMaxHeartRate)
        XCTAssertEqual(decoded.maxHeartRate, 165)
        XCTAssertEqual(decoded.zoneMode, .automatic)
    }

    func testUnreadableKeyDoesNotResetOtherSettings() throws {
        let data = Data(#"{"zoneMode":"future","workoutMode":"saveWorkout","healthZoneData":7}"#.utf8)
        let decoded = try JSONDecoder().decode(PulsrSettings.self, from: data)
        XCTAssertEqual(decoded, PulsrSettings(workoutMode: .saveWorkout))
    }

    func testSettingsRoundTripThroughDefaults() throws {
        let name = "PulsrTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = phone
        settings.maxHeartRate = 190
        settings.usesCustomMaxHeartRate = true
        settings.zoneMode = .manual
        settings.manualZoneLowerBounds = [101, 111, 121]
        settings.save(to: defaults)
        XCTAssertEqual(PulsrSettings.load(from: defaults), settings)
    }

    func testConfigureCommandCarriesZonesToWatch() throws {
        let data = try PulsrMessageCodec.encode(.command(.configure(phone.watchConfiguration)))
        guard case .command(.configure(let received)) = try PulsrMessageCodec.decode(data) else {
            return XCTFail("Expected configure command")
        }
        try assertWatchUsesPhoneZones(received)
    }

    func testApplicationContextCarriesZonesToWatch() throws {
        let context = phone.watchConfiguration.applicationContext
        XCTAssertTrue(PropertyListSerialization.propertyList(context, isValidFor: .binary))
        try assertWatchUsesPhoneZones(XCTUnwrap(WatchConfigurationSnapshot(applicationContext: context)))
    }

    private func assertWatchUsesPhoneZones(_ received: WatchConfigurationSnapshot) throws {
        var watch = PulsrSettings()
        watch.apply(received)
        let restarted = try JSONDecoder().decode(PulsrSettings.self, from: JSONEncoder().encode(watch))
        XCTAssertEqual(restarted.activeZoneProfile, phone.activeZoneProfile)
        XCTAssertEqual(restarted.workoutMode, .saveWorkout)
        XCTAssertEqual(restarted.locationMode, .outdoor)
        XCTAssertEqual(restarted.activeZoneProfile.zone(for: 125).number, 3)
    }

    func testZoneChangeIsSentToConnectedWatch() {
        var machine = BridgeSessionStateMachine()
        _ = machine.mirroringSessionAttached(sessionID: "s1", now: Date(timeIntervalSince1970: 0))
        var settings = machine.settings
        settings.healthZoneData = phone.healthZoneData
        XCTAssertEqual(
            machine.updateSettings(settings),
            [.sendWatchCommand(.configure(settings.watchConfiguration))]
        )
    }

    private struct PreviousSnapshot: Codable {
        let workoutMode: PulsrWorkoutMode
        let locationMode: PulsrLocationMode
    }

    private enum PreviousCommand: Codable {
        case stop(saveWorkout: Bool)
        case configure(PreviousSnapshot)
        case ping
    }

    private struct PreviousEnvelope: Codable {
        let v: Int
        let kind: String
        let command: PreviousCommand?
    }

    func testPreviousBuildReadsNewConfigureCommand() throws {
        let data = try PulsrMessageCodec.encode(.command(.configure(phone.watchConfiguration)))
        let envelope = try JSONDecoder().decode(PreviousEnvelope.self, from: data)
        XCTAssertEqual(envelope.v, 1)
        guard case .configure(let snapshot) = envelope.command else {
            return XCTFail("Expected configure command")
        }
        XCTAssertEqual(snapshot.workoutMode, .saveWorkout)
        XCTAssertEqual(snapshot.locationMode, .outdoor)
    }

    func testConfigureFromPreviousBuildKeepsStoredZones() throws {
        let data = try JSONEncoder().encode(PreviousEnvelope(
            v: 1,
            kind: "command",
            command: .configure(PreviousSnapshot(workoutMode: .discardSensorOnly, locationMode: .indoor))
        ))
        guard case .command(.configure(let received)) = try PulsrMessageCodec.decode(data) else {
            return XCTFail("Expected configure command")
        }
        XCTAssertNil(received.zoneProfile)

        var watch = PulsrSettings()
        watch.apply(phone.watchConfiguration)
        watch.apply(received)
        XCTAssertEqual(watch.workoutMode, .discardSensorOnly)
        XCTAssertEqual(watch.activeZoneProfile, phone.activeZoneProfile)
    }

    func testUnknownZoneSourceDoesNotDropConfigureCommand() throws {
        let data = Data("""
        {"v":1,"kind":"command","command":{"configure":{"_0":{"workoutMode":"saveWorkout",\
        "locationMode":"outdoor","zoneProfile":{"source":"future","lowerBounds":[100]}}}}}
        """.utf8)
        XCTAssertEqual(
            try PulsrMessageCodec.decode(data),
            .command(.configure(WatchConfigurationSnapshot(workoutMode: .saveWorkout, locationMode: .outdoor)))
        )
    }
}
