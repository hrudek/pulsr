import Foundation
import XCTest

final class HeartRateMeasurementTests: XCTestCase {
    func testEncodes8BitBPMWithSensorContactDetected() {
        let measurement = HeartRateMeasurement(bpm: 142, sensorContact: .supportedDetected)
        let data = measurement.encode()
        XCTAssertEqual([UInt8](data), [0b0000_0110, 142])
        XCTAssertEqual(HeartRateMeasurement.decode(data), measurement)
    }

    func testEncodes8BitBPMWithSensorContactNotDetected() {
        let measurement = HeartRateMeasurement(bpm: 0, sensorContact: .supportedNotDetected)
        let data = measurement.encode()
        XCTAssertEqual([UInt8](data), [0b0000_0100, 0])
        XCTAssertEqual(HeartRateMeasurement.decode(data), measurement)
    }

    func testEncodes8BitBPMBoundary255() {
        let measurement = HeartRateMeasurement(bpm: 255, sensorContact: .notSupported)
        let data = measurement.encode()
        XCTAssertEqual([UInt8](data), [0x00, 0xFF])
        XCTAssertEqual(HeartRateMeasurement.decode(data), measurement)
    }

    func testEncodes16BitBPMLittleEndianAbove255() {
        let measurement = HeartRateMeasurement(bpm: 260, sensorContact: .supportedDetected)
        let data = measurement.encode()
        // 260 = 0x0104 -> LE bytes [0x04, 0x01], flags = 0x01 (16-bit) | 0x06 (contact detected) = 0x07
        XCTAssertEqual([UInt8](data), [0x07, 0x04, 0x01])
        XCTAssertEqual(HeartRateMeasurement.decode(data), measurement)
    }

    func testEncodesEnergyExpendedAndRRIntervals() {
        let measurement = HeartRateMeasurement(
            bpm: 156,
            sensorContact: .supportedDetected,
            energyExpendedKJ: 512,
            rrIntervalsSeconds: [0.5, 0.75]
        )
        let data = measurement.encode()
        // Flags: 8-bit(0) | contact(0x06) | energy(0x08) | rr(0x10) = 0x1E
        // Energy: 512 = 0x0200 -> [0x00, 0x02]
        // RR: 0.5*1024=512 (0x0200 -> [0x00, 0x02]), 0.75*1024=768 (0x0300 -> [0x00, 0x03])
        XCTAssertEqual([UInt8](data), [0x1E, 156, 0x00, 0x02, 0x00, 0x02, 0x00, 0x03])
        XCTAssertEqual(HeartRateMeasurement.decode(data), measurement)
    }

    func testDecodeRejectsTruncatedPayloads() {
        XCTAssertNil(HeartRateMeasurement.decode(Data()))
        XCTAssertNil(HeartRateMeasurement.decode(Data([0x06])))
        // 16-bit flag set but only 1 BPM byte
        XCTAssertNil(HeartRateMeasurement.decode(Data([0x01, 0x80])))
        // Energy flag set without energy bytes
        XCTAssertNil(HeartRateMeasurement.decode(Data([0x08, 120, 0x01])))
        // RR flag set with odd trailing byte
        XCTAssertNil(HeartRateMeasurement.decode(Data([0x10, 120, 0x01])))
    }

    func testBatteryLevelEncoderClampsAndConvertsFraction() {
        XCTAssertEqual([UInt8](BatteryLevelEncoder.encode(percent: -10)), [0])
        XCTAssertEqual([UInt8](BatteryLevelEncoder.encode(percent: 87)), [87])
        XCTAssertEqual([UInt8](BatteryLevelEncoder.encode(percent: 150)), [100])
        XCTAssertNil(BatteryLevelEncoder.percent(fromFraction: -1.0))
        XCTAssertEqual(BatteryLevelEncoder.percent(fromFraction: 0.846), 85)
    }

    func testHeartRateZoneEvaluation() {
        XCTAssertEqual(HeartRateZone.evaluate(bpm: 105, maxHeartRate: 190).number, 1)
        XCTAssertEqual(HeartRateZone.evaluate(bpm: 125, maxHeartRate: 190).number, 2)
        XCTAssertEqual(HeartRateZone.evaluate(bpm: 145, maxHeartRate: 190).number, 3)
        XCTAssertEqual(HeartRateZone.evaluate(bpm: 162, maxHeartRate: 190).number, 4)
        XCTAssertEqual(HeartRateZone.evaluate(bpm: 178, maxHeartRate: 190).number, 5)
    }
}
