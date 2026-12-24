import Foundation
import XCTest

final class HeartRateGATTProfileTests: XCTestCase {
    func testWristSensorMatchesHeartRateProfile() {
        let services = HeartRateGATTProfile.wristSensor(model: "Apple Watch").services
        XCTAssertEqual(services.map(\.uuid), ["180D", "180F", "180A"])

        let characteristics = Dictionary(
            uniqueKeysWithValues: services.flatMap(\.characteristics).map { ($0.uuid, $0) }
        )
        XCTAssertEqual(characteristics["2A37"]?.notifies, true)
        XCTAssertEqual(characteristics["2A37"]?.isReadable, false)
        XCTAssertEqual(characteristics["2A38"]?.staticValue, Data([2]))
        XCTAssertEqual(characteristics["2A19"]?.notifies, true)
        XCTAssertEqual(characteristics["2A24"]?.staticValue, Data("Apple Watch".utf8))
    }

    /// CoreBluetooth raises an exception for a fixed value on a characteristic that is not read-only.
    func testFixedValuesAreReadOnly() {
        for characteristic in HeartRateGATTProfile.wristSensor(model: "X").services.flatMap(\.characteristics)
        where characteristic.staticValue != nil {
            XCTAssertTrue(characteristic.isReadable, characteristic.uuid)
            XCTAssertFalse(characteristic.notifies, characteristic.uuid)
        }
    }
}
