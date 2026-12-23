import Foundation
import XCTest

final class PulsrMessageCodecTests: XCTestCase {
    func testRoundTripsTelemetryMessage() throws {
        let message = PulsrMessage.telemetry(HeartRateTelemetry(
            bpm: 148,
            timestamp: 1_735_000_000,
            sensorContact: true,
            watchBatteryPercent: 78,
            workoutState: .running,
            sessionID: "session-42"
        ))
        let encoded = try PulsrMessageCodec.encode(message)
        XCTAssertLessThan(encoded.count, 256)
        let decoded = try PulsrMessageCodec.decode(encoded)
        XCTAssertEqual(decoded, message)
    }

    func testRoundTripsStatusAndCommands() throws {
        let messages: [PulsrMessage] = [
            .status(WatchStatusUpdate(workoutState: .ended, watchBatteryPercent: 64, detail: nil, sessionID: "s1")),
            .command(.stop(saveWorkout: false)),
            .command(.stop(saveWorkout: true)),
            .command(.configure(WatchConfigurationSnapshot(workoutMode: .saveWorkout, locationMode: .outdoor))),
            .command(.ping),
        ]
        for message in messages {
            let data = try PulsrMessageCodec.encode(message)
            XCTAssertEqual(try PulsrMessageCodec.decode(data), message)
        }
    }

    func testRejectsUnsupportedVersionAndUnknownKind() {
        let badVersion = Data(#"{"v":99,"kind":"command","command":{"ping":{}}}"#.utf8)
        XCTAssertThrowsError(try PulsrMessageCodec.decode(badVersion)) { error in
            XCTAssertEqual(error as? PulsrCodecError, .unsupportedVersion(99))
        }

        let badKind = Data(#"{"v":1,"kind":"bogus"}"#.utf8)
        XCTAssertThrowsError(try PulsrMessageCodec.decode(badKind)) { error in
            XCTAssertEqual(error as? PulsrCodecError, .unknownKind("bogus"))
        }

        let missingPayload = Data(#"{"v":1,"kind":"telemetry"}"#.utf8)
        XCTAssertThrowsError(try PulsrMessageCodec.decode(missingPayload)) { error in
            XCTAssertEqual(error as? PulsrCodecError, .missingPayload("telemetry"))
        }
    }
}
