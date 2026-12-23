import CoreBluetooth
import Foundation
import OSLog

/// CoreBluetooth peripheral implementing the Bluetooth SIG Heart Rate Service (0x180D),
/// Battery Service (0x180F), and Device Information Service (0x180A) with State Preservation
/// and Flow Control for reliable background streaming to bike computers such as the BSC300T.
final class HeartRatePeripheralManager: NSObject, @unchecked Sendable {
    struct Callbacks: Sendable {
        var onStateChange: @Sendable (BluetoothAvailability) -> Void
        var onRestored: @Sendable (Bool, Int) -> Void
        var onCentralSubscribed: @Sendable (Int) -> Void
        var onCentralUnsubscribed: @Sendable (Int) -> Void
        var onAdvertisingError: @Sendable (String) -> Void
    }

    private let logger = Logger(subsystem: "dev.rudek.pulsr", category: "BLEPeripheral")
    private let queue = DispatchQueue(label: "dev.rudek.pulsr.ble.peripheral", qos: .userInitiated)
    private var manager: CBPeripheralManager?
    private let callbacks: Callbacks

    private var heartRateCharacteristic: CBMutableCharacteristic?
    private var batteryLevelCharacteristic: CBMutableCharacteristic?
    private var servicesConfigured = false

    private var subscribedCentralIDs: Set<UUID> = []
    private var desiredAdvertisingName: String?
    private var shouldAdvertise = false

    private var pendingHeartRateData: Data?
    private var pendingBatteryData: Data?
    private var latestBatteryData: Data = BatteryLevelEncoder.encode(percent: 100)

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
        super.init()
        let options: [String: Any] = [
            CBPeripheralManagerOptionRestoreIdentifierKey: PulsrConstants.restoreIdentifier,
            CBPeripheralManagerOptionShowPowerAlertKey: true,
        ]
        self.manager = CBPeripheralManager(delegate: self, queue: queue, options: options)
    }

    func startAdvertising(name: String) {
        queue.async { [weak self] in
            guard let self, let manager = self.manager else { return }
            self.desiredAdvertisingName = name
            self.shouldAdvertise = true

            guard manager.state == .poweredOn else { return }
            self.ensureServicesConfigured(on: manager)
            self.beginAdvertising(on: manager, name: name)
        }
    }

    func stopAdvertising() {
        queue.async { [weak self] in
            guard let self, let manager = self.manager else { return }
            self.shouldAdvertise = false
            self.pendingHeartRateData = nil
            if manager.isAdvertising {
                manager.stopAdvertising()
                self.logger.info("Stopped BLE heart rate advertising")
            }
        }
    }

    func publishHeartRate(_ measurement: HeartRateMeasurement) {
        let payload = measurement.encode()
        queue.async { [weak self] in
            guard let self, let manager = self.manager, manager.state == .poweredOn else { return }
            guard let characteristic = self.heartRateCharacteristic, !self.subscribedCentralIDs.isEmpty else { return }
            if !manager.updateValue(payload, for: characteristic, onSubscribedCentrals: nil) {
                // Coalesce: keep only the freshest heart rate measurement for flow-control retry.
                self.pendingHeartRateData = payload
            } else {
                self.pendingHeartRateData = nil
            }
        }
    }

    func publishBatteryLevel(_ percent: Int) {
        let payload = BatteryLevelEncoder.encode(percent: percent)
        queue.async { [weak self] in
            guard let self else { return }
            self.latestBatteryData = payload
            guard let manager = self.manager, manager.state == .poweredOn else { return }
            guard let characteristic = self.batteryLevelCharacteristic else { return }
            if !manager.updateValue(payload, for: characteristic, onSubscribedCentrals: nil) {
                self.pendingBatteryData = payload
            } else {
                self.pendingBatteryData = nil
            }
        }
    }

    private func ensureServicesConfigured(on manager: CBPeripheralManager) {
        guard !servicesConfigured else { return }
        servicesConfigured = true

        // 1. Heart Rate Service (0x180D)
        let hrChar = CBMutableCharacteristic(
            type: CBUUID(string: PulsrBluetoothUUID.heartRateMeasurement),
            properties: [.notify],
            value: nil,
            permissions: []
        )
        let locationChar = CBMutableCharacteristic(
            type: CBUUID(string: PulsrBluetoothUUID.bodySensorLocation),
            properties: [.read],
            value: Data([BodySensorLocation.wrist.rawValue]),
            permissions: [.readable]
        )
        let hrService = CBMutableService(type: CBUUID(string: PulsrBluetoothUUID.heartRateService), primary: true)
        hrService.characteristics = [hrChar, locationChar]
        heartRateCharacteristic = hrChar

        // 2. Battery Service (0x180F)
        let batteryChar = CBMutableCharacteristic(
            type: CBUUID(string: PulsrBluetoothUUID.batteryLevel),
            properties: [.read, .notify],
            value: nil,
            permissions: [.readable]
        )
        let batteryService = CBMutableService(type: CBUUID(string: PulsrBluetoothUUID.batteryService), primary: true)
        batteryService.characteristics = [batteryChar]
        batteryLevelCharacteristic = batteryChar

        // 3. Device Information Service (0x180A)
        let manufacturerChar = CBMutableCharacteristic(
            type: CBUUID(string: PulsrBluetoothUUID.manufacturerName),
            properties: [.read],
            value: Data("Pulsr".utf8),
            permissions: [.readable]
        )
        let modelChar = CBMutableCharacteristic(
            type: CBUUID(string: PulsrBluetoothUUID.modelNumber),
            properties: [.read],
            value: Data("Apple Watch Bridge".utf8),
            permissions: [.readable]
        )
        let deviceInfoService = CBMutableService(
            type: CBUUID(string: PulsrBluetoothUUID.deviceInformationService),
            primary: true
        )
        deviceInfoService.characteristics = [manufacturerChar, modelChar]

        manager.add(hrService)
        manager.add(batteryService)
        manager.add(deviceInfoService)
        logger.info("Registered BLE GATT services: 0x180D, 0x180F, 0x180A")
    }

    private func beginAdvertising(on manager: CBPeripheralManager, name: String) {
        if manager.isAdvertising {
            manager.stopAdvertising()
        }
        // Keep 0x180D primary in the advertising packet so bike computers discover the HRM immediately.
        let advertisement: [String: Any] = [
            CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: PulsrBluetoothUUID.heartRateService)],
            CBAdvertisementDataLocalNameKey: name,
        ]
        manager.startAdvertising(advertisement)
        logger.info("Started BLE advertising as '\(name, privacy: .public)'")
    }

    private func flushPendingValues(on manager: CBPeripheralManager) {
        if let hrData = pendingHeartRateData, let hrChar = heartRateCharacteristic {
            if manager.updateValue(hrData, for: hrChar, onSubscribedCentrals: nil) {
                pendingHeartRateData = nil
            } else {
                return
            }
        }
        if let batData = pendingBatteryData, let batChar = batteryLevelCharacteristic {
            if manager.updateValue(batData, for: batChar, onSubscribedCentrals: nil) {
                pendingBatteryData = nil
            }
        }
    }

    private static func mapState(_ state: CBManagerState) -> BluetoothAvailability {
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

extension HeartRatePeripheralManager: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let mapped = Self.mapState(peripheral.state)
        logger.info("BLE peripheral state: \(mapped.rawValue, privacy: .public)")

        if mapped == .poweredOn {
            ensureServicesConfigured(on: peripheral)
            if shouldAdvertise, let name = desiredAdvertisingName {
                beginAdvertising(on: peripheral, name: name)
            }
        }
        callbacks.onStateChange(mapped)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, willRestoreState dict: [String: Any]) {
        logger.info("Restoring BLE peripheral state from background")
        if let services = dict[CBPeripheralManagerRestoredStateServicesKey] as? [CBMutableService] {
            for service in services {
                for characteristic in service.characteristics ?? [] {
                    guard let mutable = characteristic as? CBMutableCharacteristic else { continue }
                    if mutable.uuid == CBUUID(string: PulsrBluetoothUUID.heartRateMeasurement) {
                        heartRateCharacteristic = mutable
                        servicesConfigured = true
                        for central in mutable.subscribedCentrals ?? [] {
                            subscribedCentralIDs.insert(central.identifier)
                        }
                    } else if mutable.uuid == CBUUID(string: PulsrBluetoothUUID.batteryLevel) {
                        batteryLevelCharacteristic = mutable
                    }
                }
            }
        }

        let restoredAdvertising = dict[CBPeripheralManagerRestoredStateAdvertisementDataKey] != nil
        if restoredAdvertising {
            shouldAdvertise = true
        }
        let count = subscribedCentralIDs.count
        logger.info("Restored BLE state: advertising=\(restoredAdvertising), subscribers=\(count)")
        callbacks.onRestored(restoredAdvertising, count)
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: (any Error)?) {
        if let error {
            logger.error("BLE advertising failed: \(error.localizedDescription, privacy: .public)")
            callbacks.onAdvertisingError(error.localizedDescription)
        }
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        guard characteristic.uuid == CBUUID(string: PulsrBluetoothUUID.heartRateMeasurement) else { return }
        subscribedCentralIDs.insert(central.identifier)
        let count = subscribedCentralIDs.count
        logger.info("Bike computer subscribed to 0x2A37 (active subscribers: \(count))")
        callbacks.onCentralSubscribed(count)
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        guard characteristic.uuid == CBUUID(string: PulsrBluetoothUUID.heartRateMeasurement) else { return }
        subscribedCentralIDs.remove(central.identifier)
        let count = subscribedCentralIDs.count
        logger.info("Bike computer unsubscribed from 0x2A37 (active subscribers: \(count))")
        callbacks.onCentralUnsubscribed(count)
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        flushPendingValues(on: peripheral)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        if request.characteristic.uuid == CBUUID(string: PulsrBluetoothUUID.batteryLevel) {
            guard request.offset <= latestBatteryData.count else {
                peripheral.respond(to: request, withResult: .invalidOffset)
                return
            }
            request.value = latestBatteryData.subdata(in: request.offset..<latestBatteryData.count)
            peripheral.respond(to: request, withResult: .success)
            return
        }
        peripheral.respond(to: request, withResult: .attributeNotFound)
    }
}
