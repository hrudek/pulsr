import Foundation
import XCTest

final class BridgeSessionStateMachineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_766_500_000)

    func testOneTapStartFromPhoneLaunchesWatchAndAdvertises() {
        var sm = BridgeSessionStateMachine()
        XCTAssertEqual(sm.bluetoothStateChanged(.poweredOn), [])

        let effects = sm.startBridge(now: t0)
        XCTAssertTrue(sm.isBridgeActive)
        XCTAssertTrue(sm.isAdvertising)
        XCTAssertEqual(sm.watchState, .starting)
        XCTAssertEqual(effects, [
            .startAdvertising(name: "Pulsr HR"),
            .launchWatchApp(.indoor),
        ])
        XCTAssertEqual(sm.pipelineStage(at: t0), .startingWatch)
    }

    func testKeepAliveAndStaleTimeoutDetection() {
        var sm = BridgeSessionStateMachine(settings: PulsrSettings(staleHeartRateSeconds: 15))
        _ = sm.bluetoothStateChanged(.poweredOn)
        _ = sm.startBridge(now: t0)

        let hrEffects = sm.receiveWatchMessage(
            .telemetry(HeartRateTelemetry(
                bpm: 152,
                timestamp: t0.timeIntervalSince1970,
                sensorContact: true,
                watchBatteryPercent: 82,
                workoutState: .running,
                sessionID: "w1"
            )),
            now: t0
        )
        XCTAssertTrue(hrEffects.contains(.publishBatteryLevel(82)))
        XCTAssertEqual(sm.pipelineStage(at: t0), .waitingForBikeComputer)

        let subEffects = sm.centralSubscribed(totalCount: 1, now: t0.addingTimeInterval(2))
        XCTAssertEqual(subEffects, [
            .notifyBikeComputerConnected,
            .publishHeartRate(HeartRateMeasurement(bpm: 152, sensorContact: .supportedDetected)),
            .publishBatteryLevel(82),
        ])
        XCTAssertEqual(sm.pipelineStage(at: t0.addingTimeInterval(2)), .streaming)

        // At t0 + 10s (within 15s stale window): 1-Hz keep-alive repeats 152 BPM with contact detected.
        let freshTick = sm.tick(now: t0.addingTimeInterval(10))
        XCTAssertEqual(freshTick, [
            .publishHeartRate(HeartRateMeasurement(bpm: 152, sensorContact: .supportedDetected)),
        ])

        // At t0 + 16s (past 15s stale window): reports sensor contact lost and 0 BPM.
        let staleTick = sm.tick(now: t0.addingTimeInterval(16))
        XCTAssertEqual(staleTick, [
            .publishHeartRate(HeartRateMeasurement(bpm: 0, sensorContact: .supportedNotDetected)),
        ])
    }

    func testAutoStopAfterDisconnectGracePeriodAndReconnectCancellation() {
        var sm = BridgeSessionStateMachine(settings: PulsrSettings(
            workoutMode: .discardSensorOnly,
            autoStopOnDisconnect: true,
            disconnectGraceSeconds: 180
        ))
        _ = sm.bluetoothStateChanged(.poweredOn)
        _ = sm.startBridge(now: t0)
        _ = sm.mirroringSessionAttached(sessionID: "w1", now: t0)
        _ = sm.centralSubscribed(totalCount: 1, now: t0.addingTimeInterval(5))

        // Bike computer disconnects at t0 + 60s
        let disconnectAt = t0.addingTimeInterval(60)
        _ = sm.centralUnsubscribed(totalCount: 0, now: disconnectAt)
        XCTAssertEqual(sm.disconnectSecondsRemaining(at: disconnectAt.addingTimeInterval(30)), 150)
        XCTAssertEqual(sm.pipelineStage(at: disconnectAt.addingTimeInterval(30)), .reconnecting(secondsRemaining: 150))

        // Reconnect before timeout cancels auto-stop
        _ = sm.centralSubscribed(totalCount: 1, now: disconnectAt.addingTimeInterval(40))
        XCTAssertNil(sm.disconnectSecondsRemaining(at: disconnectAt.addingTimeInterval(50)))
        XCTAssertEqual(sm.pipelineStage(at: disconnectAt.addingTimeInterval(50)), .streaming)

        // Disconnect again and wait full 180s grace window
        let secondDisconnect = disconnectAt.addingTimeInterval(100)
        _ = sm.centralUnsubscribed(totalCount: 0, now: secondDisconnect)
        XCTAssertEqual(sm.tick(now: secondDisconnect.addingTimeInterval(179)), [])
        XCTAssertTrue(sm.isBridgeActive)

        let autoStopEffects = sm.tick(now: secondDisconnect.addingTimeInterval(180))
        XCTAssertEqual(autoStopEffects, [
            .autoStopTriggered,
            .sendWatchCommand(.stop(saveWorkout: false)),
            .stopAdvertising,
        ])
        XCTAssertFalse(sm.isBridgeActive)
        XCTAssertFalse(sm.isAdvertising)
        XCTAssertEqual(sm.watchState, .idle)
    }

    func testStartDirectlyFromAppleWatchActivatesBridgeAndAdvertising() {
        var sm = BridgeSessionStateMachine()
        _ = sm.bluetoothStateChanged(.poweredOn)

        let effects = sm.mirroringSessionAttached(sessionID: "watch-init-1", now: t0)
        XCTAssertTrue(sm.isBridgeActive)
        XCTAssertTrue(sm.isAdvertising)
        XCTAssertEqual(sm.watchState, .running)
        XCTAssertEqual(effects, [
            .startAdvertising(name: "Pulsr HR"),
            .sendWatchCommand(.configure(WatchConfigurationSnapshot(workoutMode: .discardSensorOnly, locationMode: .indoor))),
        ])

        // Re-attaching mirroring handler on reconnect should not drop BLE or duplicate startAdvertising.
        _ = sm.centralSubscribed(totalCount: 1, now: t0.addingTimeInterval(5))
        let reconnectEffects = sm.mirroringSessionAttached(sessionID: "watch-init-1", now: t0.addingTimeInterval(12))
        XCTAssertEqual(sm.subscribedCentralCount, 1)
        XCTAssertEqual(reconnectEffects, [
            .sendWatchCommand(.configure(WatchConfigurationSnapshot(workoutMode: .discardSensorOnly, locationMode: .indoor))),
        ])
    }

    func testSaveWorkoutModePropagatesToStopCommand() {
        var sm = BridgeSessionStateMachine(settings: PulsrSettings(workoutMode: .saveWorkout))
        _ = sm.bluetoothStateChanged(.poweredOn)
        _ = sm.startBridge(now: t0)
        _ = sm.mirroringSessionAttached(sessionID: "w2", now: t0)

        let stopEffects = sm.stopBridge()
        XCTAssertEqual(stopEffects, [
            .sendWatchCommand(.stop(saveWorkout: true)),
            .stopAdvertising,
        ])
    }

    func testPeripheralRestorationPreservesActiveBridge() {
        var sm = BridgeSessionStateMachine()
        sm.peripheralRestored(isAdvertising: true, subscribedCount: 1, now: t0)
        XCTAssertTrue(sm.isBridgeActive)
        XCTAssertTrue(sm.isAdvertising)
        XCTAssertEqual(sm.subscribedCentralCount, 1)
        XCTAssertTrue(sm.hasConnectedCentralInSession)
    }

    func testSettingsNormalizationClampsExtremeValues() {
        let raw = PulsrSettings(
            disconnectGraceSeconds: 5,
            staleHeartRateSeconds: 999,
            maxHeartRate: 50,
            advertisedName: "   "
        )
        let clean = raw.normalized()
        XCTAssertEqual(clean.disconnectGraceSeconds, 30)
        XCTAssertEqual(clean.staleHeartRateSeconds, 60)
        XCTAssertEqual(clean.maxHeartRate, 120)
        XCTAssertEqual(clean.advertisedName, "Pulsr HR")
    }
}
