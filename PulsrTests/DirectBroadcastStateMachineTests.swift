import Foundation
import XCTest

final class DirectBroadcastStateMachineTests: XCTestCase {
    private let bikeComputer = UUID()

    private func makeMachine() -> DirectBroadcastStateMachine {
        DirectBroadcastStateMachine(profile: .wristSensor(model: "Apple Watch"))
    }

    private func makeSearching() -> DirectBroadcastStateMachine {
        var machine = makeMachine()
        _ = machine.handle(.start)
        _ = machine.handle(.availabilityChanged(.poweredOn))
        for uuid in ["180D", "180F", "180A"] { _ = machine.handle(.serviceAdded(uuid: uuid, error: nil)) }
        _ = machine.handle(.advertisingStarted(error: nil))
        return machine
    }

    func testStartAdvertisesOnceAllServicesAreAdded() {
        var machine = makeMachine()
        XCTAssertEqual(machine.handle(.start), [])
        XCTAssertEqual(machine.phase, .preparing)
        XCTAssertEqual(machine.handle(.availabilityChanged(.poweredOn)), [.publishServices])
        XCTAssertEqual(machine.handle(.serviceAdded(uuid: "180D", error: nil)), [])
        XCTAssertEqual(machine.handle(.serviceAdded(uuid: "180F", error: nil)), [])
        XCTAssertEqual(machine.handle(.serviceAdded(uuid: "180A", error: nil)), [.startAdvertising])
        XCTAssertEqual(machine.phase, .preparing)
        XCTAssertEqual(machine.handle(.advertisingStarted(error: nil)), [])
        XCTAssertEqual(machine.phase, .searching)
    }

    func testSecondStartIsIgnored() {
        var machine = makeSearching()
        XCTAssertEqual(machine.handle(.start), [])
        XCTAssertEqual(machine.phase, .searching)
    }

    func testOnlyARejectedHeartRateServiceIsFatal() {
        var machine = makeMachine()
        _ = machine.handle(.start)
        _ = machine.handle(.availabilityChanged(.poweredOn))
        XCTAssertEqual(machine.handle(.serviceAdded(uuid: "180F", error: "not allowed")), [])
        XCTAssertEqual(machine.phase, .preparing)
        XCTAssertEqual(machine.handle(.serviceAdded(uuid: "180D", error: "not allowed")), [.tearDown])
        XCTAssertEqual(machine.phase, .failed(.serviceRejected("not allowed")))
    }

    func testUnusableBluetoothFails() {
        for (availability, failure) in [
            (BluetoothAvailability.unsupported, DirectBroadcastFailure.bluetoothUnsupported),
            (.unauthorized, .bluetoothUnauthorized),
        ] {
            var machine = makeMachine()
            _ = machine.handle(.start)
            XCTAssertEqual(machine.handle(.availabilityChanged(availability)), [.tearDown])
            XCTAssertEqual(machine.phase, .failed(failure))
        }
    }

    func testAdvertisingErrorTimeoutAndMissingRoleFail() {
        for (event, failure) in [
            (DirectBroadcastStateMachine.Event.advertisingStarted(error: "x"), DirectBroadcastFailure.advertisingRejected("x")),
            (.startTimedOut, .timedOut),
            (.peripheralRoleFailed("nil"), .peripheralRoleUnavailable("nil")),
        ] {
            var machine = makeMachine()
            _ = machine.handle(.start)
            XCTAssertEqual(machine.handle(event), [.tearDown])
            XCTAssertEqual(machine.phase, .failed(failure))
            XCTAssertFalse(machine.isActive)
        }
    }

    func testDisconnectAdvertisesAgainAndReconnects() {
        var machine = makeSearching()
        XCTAssertEqual(machine.handle(.subscribed(bikeComputer)), [])
        XCTAssertEqual(machine.phase, .connected(subscribers: 1))
        XCTAssertEqual(machine.handle(.unsubscribed(bikeComputer)), [.startAdvertising])
        _ = machine.handle(.advertisingStarted(error: nil))
        XCTAssertEqual(machine.phase, .searching)
        _ = machine.handle(.subscribed(bikeComputer))
        XCTAssertEqual(machine.phase, .connected(subscribers: 1))
    }

    func testOneOfTwoCentralsLeavingKeepsConnection() {
        var machine = makeSearching()
        _ = machine.handle(.subscribed(bikeComputer))
        _ = machine.handle(.subscribed(UUID()))
        XCTAssertEqual(machine.handle(.unsubscribed(bikeComputer)), [])
        XCTAssertEqual(machine.phase, .connected(subscribers: 1))
    }

    func testBluetoothOffRecoversByPublishingAgain() {
        var machine = makeSearching()
        _ = machine.handle(.subscribed(bikeComputer))
        XCTAssertEqual(machine.handle(.availabilityChanged(.poweredOff)), [])
        XCTAssertEqual(machine.phase, .bluetoothOff)
        XCTAssertEqual(machine.handle(.startTimedOut), [])
        XCTAssertEqual(machine.handle(.availabilityChanged(.poweredOn)), [.publishServices])
        XCTAssertEqual(machine.phase, .preparing)
    }

    func testStopTearsDownAndLateCallbacksAreIgnored() {
        var machine = makeSearching()
        XCTAssertEqual(machine.handle(.stop), [.tearDown])
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertEqual(machine.handle(.stop), [])
        XCTAssertEqual(machine.handle(.availabilityChanged(.poweredOn)), [])
        XCTAssertEqual(machine.handle(.subscribed(bikeComputer)), [])
        XCTAssertEqual(machine.phase, .idle)
    }
}
