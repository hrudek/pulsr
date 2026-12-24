import Foundation
import XCTest

final class DirectStartTimeoutTests: XCTestCase {
    func testExpiresAfterLimit() {
        var timeout = DirectStartTimeout(limit: 10)
        XCTAssertFalse(timeout.hasExpired(at: 100, isPermissionPending: false))
        XCTAssertFalse(timeout.hasExpired(at: 109, isPermissionPending: false))
        XCTAssertTrue(timeout.hasExpired(at: 110, isPermissionPending: false))
    }

    func testFullLimitStartsWhenPermissionIsDecided() {
        var timeout = DirectStartTimeout(limit: 10)
        for now in stride(from: 0.0, through: 60, by: 1) {
            XCTAssertFalse(timeout.hasExpired(at: now, isPermissionPending: true))
        }
        XCTAssertFalse(timeout.hasExpired(at: 61, isPermissionPending: false))
        XCTAssertFalse(timeout.hasExpired(at: 70, isPermissionPending: false))
        XCTAssertTrue(timeout.hasExpired(at: 71, isPermissionPending: false))
    }

    func testResetStartsOver() {
        var timeout = DirectStartTimeout(limit: 10)
        _ = timeout.hasExpired(at: 0, isPermissionPending: false)
        timeout.reset()
        XCTAssertFalse(timeout.hasExpired(at: 50, isPermissionPending: false))
        XCTAssertFalse(timeout.hasExpired(at: 59, isPermissionPending: false))
    }
}
