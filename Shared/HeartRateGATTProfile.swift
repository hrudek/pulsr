import Foundation

/// GATT services a heart rate sensor offers to a bike computer, in registration order.
public struct HeartRateGATTProfile: Sendable, Equatable {
    public struct Characteristic: Sendable, Equatable {
        public let uuid: String
        public let isReadable: Bool
        public let notifies: Bool
        /// Fixed value served by the system; `nil` for values that change at runtime.
        public let staticValue: Data?
    }

    public struct Service: Sendable, Equatable {
        public let uuid: String
        public let characteristics: [Characteristic]
    }

    public let services: [Service]

    public static func wristSensor(model: String) -> HeartRateGATTProfile {
        func fixed(_ uuid: String, _ value: Data) -> Characteristic {
            Characteristic(uuid: uuid, isReadable: true, notifies: false, staticValue: value)
        }
        return HeartRateGATTProfile(services: [
            Service(uuid: PulsrBluetoothUUID.heartRateService, characteristics: [
                Characteristic(
                    uuid: PulsrBluetoothUUID.heartRateMeasurement,
                    isReadable: false,
                    notifies: true,
                    staticValue: nil
                ),
                fixed(PulsrBluetoothUUID.bodySensorLocation, Data([BodySensorLocation.wrist.rawValue])),
            ]),
            Service(uuid: PulsrBluetoothUUID.batteryService, characteristics: [
                Characteristic(
                    uuid: PulsrBluetoothUUID.batteryLevel,
                    isReadable: true,
                    notifies: true,
                    staticValue: nil
                ),
            ]),
            Service(uuid: PulsrBluetoothUUID.deviceInformationService, characteristics: [
                fixed(PulsrBluetoothUUID.manufacturerName, Data("Pulsr".utf8)),
                fixed(PulsrBluetoothUUID.modelNumber, Data(model.utf8)),
            ]),
        ])
    }
}
