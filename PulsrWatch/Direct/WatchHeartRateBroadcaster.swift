@preconcurrency import CoreBluetooth
import Foundation
import OSLog

/// Advertises the Bluetooth Heart Rate Service (0x180D) from the Apple Watch itself, without an iPhone.
/// watchOS documents no support for the peripheral role; `PulsrPeripheralFactory` explains how it is reached.
final class WatchHeartRateBroadcaster: NSObject, @unchecked Sendable {
    struct Status: Sendable, Equatable {
        var phase: DirectBroadcastPhase
        /// Raw CoreBluetooth state and last error, for diagnosis on the Watch without a Mac.
        var diagnostics: String
    }

    private let logger = Logger(subsystem: "dev.rudek.pulsr.watch", category: "DirectBroadcast")
    private let queue = DispatchQueue(label: "dev.rudek.pulsr.watch.broadcast", qos: .userInitiated)
    private let name: String
    private let profile: HeartRateGATTProfile
    private let onStatusChange: @Sendable (Status) -> Void

    private var machine: DirectBroadcastStateMachine
    private var manager: CBPeripheralManager?
    private var notifyingCharacteristics: [String: CBMutableCharacteristic] = [:]
    private var pendingValues: [String: Data] = [:]
    private var batteryLevel = BatteryLevelEncoder.encode(percent: 100)
    private var startTimer: DispatchWorkItem?
    private var startTimeout = DirectStartTimeout(limit: 10)
    private var lastBluetoothError: String?
    private var lastStatus: Status?

    init(
        name: String = PulsrConstants.defaultAdvertisedName,
        profile: HeartRateGATTProfile = .wristSensor(model: "Apple Watch"),
        onStatusChange: @escaping @Sendable (Status) -> Void
    ) {
        self.name = name
        self.profile = profile
        self.machine = DirectBroadcastStateMachine(profile: profile)
        self.onStatusChange = onStatusChange
        super.init()
    }

    func start() {
        queue.async { [self] in
            guard !machine.isActive else { return }
            lastBluetoothError = nil
            lastStatus = nil
            handle(.start)
            do {
                manager = try PulsrPeripheralFactory.makeManager(delegate: self, queue: queue)
            } catch {
                fail(error)
            }
        }
    }

    /// Returns once advertising has been told to stop and the services are removed.
    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                handle(.stop)
                continuation.resume()
            }
        }
    }

    func publishHeartRate(_ measurement: HeartRateMeasurement) {
        queue.async { [self] in
            send(measurement.encode(), to: PulsrBluetoothUUID.heartRateMeasurement)
        }
    }

    func publishBatteryLevel(_ percent: Int) {
        queue.async { [self] in
            let level = BatteryLevelEncoder.encode(percent: percent)
            guard level != batteryLevel else { return }
            batteryLevel = level
            send(batteryLevel, to: PulsrBluetoothUUID.batteryLevel)
        }
    }

    private func handle(_ event: DirectBroadcastStateMachine.Event) {
        for action in machine.handle(event) {
            switch action {
            case .publishServices: publishServices()
            case .startAdvertising: startAdvertising()
            case .tearDown: tearDown()
            }
        }
        updateStartTimer()
        reportStatus()
    }

    private func fail(_ error: any Error) {
        lastBluetoothError = error.localizedDescription
        handle(.peripheralRoleFailed(error.localizedDescription))
    }

    private func publishServices() {
        guard let manager else { return }
        manager.removeAllServices()
        notifyingCharacteristics = [:]
        pendingValues = [:]
        do {
            for service in try profile.services.map(makeService) {
                try PulsrPeripheralFactory.add(service, to: manager)
            }
        } catch {
            fail(error)
        }
    }

    private func makeService(_ service: HeartRateGATTProfile.Service) throws -> CBMutableService {
        let characteristics = try service.characteristics.map { characteristic in
            var properties: CBCharacteristicProperties = []
            if characteristic.isReadable { properties.insert(.read) }
            if characteristic.notifies { properties.insert(.notify) }
            let mutable = try PulsrPeripheralFactory.makeCharacteristic(
                type: CBUUID(string: characteristic.uuid),
                properties: properties,
                value: characteristic.staticValue,
                permissions: characteristic.isReadable ? [.readable] : []
            )
            if characteristic.notifies { notifyingCharacteristics[characteristic.uuid] = mutable }
            return mutable
        }
        return try PulsrPeripheralFactory.makePrimaryService(
            type: CBUUID(string: service.uuid),
            characteristics: characteristics
        )
    }

    private func startAdvertising() {
        guard let manager else { return }
        if manager.isAdvertising { manager.stopAdvertising() }
        do {
            try PulsrPeripheralFactory.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: PulsrBluetoothUUID.heartRateService)],
                CBAdvertisementDataLocalNameKey: name,
            ], on: manager)
        } catch {
            fail(error)
        }
    }

    private func tearDown() {
        reportStatus()
        if let manager {
            manager.delegate = nil
            if manager.state == .poweredOn {
                manager.stopAdvertising()
                manager.removeAllServices()
            }
        }
        manager = nil
        notifyingCharacteristics = [:]
        pendingValues = [:]
    }

    /// Keeps only the newest value per characteristic while the transmit queue is full.
    private func send(_ value: Data, to uuid: String) {
        guard let manager, manager.state == .poweredOn, let characteristic = notifyingCharacteristics[uuid],
              case .connected = machine.phase
        else { return }
        pendingValues[uuid] = manager.updateValue(value, for: characteristic, onSubscribedCentrals: nil) ? nil : value
    }

    private func updateStartTimer() {
        guard machine.phase == .preparing else {
            startTimer?.cancel()
            startTimer = nil
            startTimeout.reset()
            return
        }
        guard startTimer == nil else { return }
        let timer = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.startTimer = nil
            if self.startTimeout.hasExpired(
                at: ProcessInfo.processInfo.systemUptime,
                isPermissionPending: CBManager.authorization == .notDetermined
            ) {
                self.handle(.startTimedOut)
            } else {
                self.updateStartTimer()
            }
        }
        startTimer = timer
        queue.asyncAfter(deadline: .now() + 1, execute: timer)
    }

    private func reportStatus() {
        var status = Status(phase: machine.phase, diagnostics: lastStatus?.diagnostics ?? "")
        if let manager {
            status.diagnostics = [
                "state=\(manager.state.rawValue)",
                "auth=\(CBManager.authorization.rawValue)",
                "adv=\(manager.isAdvertising ? 1 : 0)",
                lastBluetoothError,
            ].compactMap(\.self).joined(separator: " ")
        } else if let lastBluetoothError {
            status.diagnostics = lastBluetoothError
        }
        guard status != lastStatus else { return }
        lastStatus = status
        logger.info("Direct broadcast \(String(describing: status.phase), privacy: .public) [\(status.diagnostics, privacy: .public)]")
        onStatusChange(status)
    }

    private static func describe(_ error: (any Error)?) -> String? {
        guard let error = error as NSError? else { return nil }
        return "\(error.domain) \(error.code): \(error.localizedDescription)"
    }

    private static func availability(_ state: CBManagerState) -> BluetoothAvailability {
        switch state {
        case .unknown: .unknown
        case .resetting: .resetting
        case .unsupported: .unsupported
        case .unauthorized: .unauthorized
        case .poweredOff: .poweredOff
        case .poweredOn: .poweredOn
        @unknown default: .unknown
        }
    }
}

extension WatchHeartRateBroadcaster: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        handle(.availabilityChanged(Self.availability(peripheral.state)))
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: (any Error)?) {
        guard peripheral === manager else { return }
        let message = Self.describe(error)
        if let message { lastBluetoothError = "\(service.uuid.uuidString) \(message)" }
        handle(.serviceAdded(uuid: service.uuid.uuidString, error: message))
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: (any Error)?) {
        guard peripheral === manager else { return }
        let message = Self.describe(error)
        if let message { lastBluetoothError = message }
        handle(.advertisingStarted(error: message))
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        guard peripheral === manager,
              characteristic.uuid.uuidString == PulsrBluetoothUUID.heartRateMeasurement else { return }
        handle(.subscribed(central.identifier))
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        guard peripheral === manager,
              characteristic.uuid.uuidString == PulsrBluetoothUUID.heartRateMeasurement else { return }
        handle(.unsubscribed(central.identifier))
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        for uuid in [PulsrBluetoothUUID.heartRateMeasurement, PulsrBluetoothUUID.batteryLevel] {
            guard let value = pendingValues[uuid] else { continue }
            send(value, to: uuid)
            if pendingValues[uuid] != nil { return }
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard request.characteristic.uuid.uuidString == PulsrBluetoothUUID.batteryLevel else {
            peripheral.respond(to: request, withResult: .attributeNotFound)
            return
        }
        guard request.offset <= batteryLevel.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = batteryLevel.subdata(in: request.offset..<batteryLevel.count)
        peripheral.respond(to: request, withResult: .success)
    }
}
