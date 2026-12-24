import Foundation

/// Standard Bluetooth SIG GATT UUIDs used by Pulsr's BLE peripheral bridge.
public enum PulsrBluetoothUUID {
    /// Heart Rate Service (0x180D)
    public static let heartRateService = "180D"
    /// Heart Rate Measurement Characteristic (0x2A37, Notify)
    public static let heartRateMeasurement = "2A37"
    /// Body Sensor Location Characteristic (0x2A38, Read)
    public static let bodySensorLocation = "2A38"

    /// Battery Service (0x180F)
    public static let batteryService = "180F"
    /// Battery Level Characteristic (0x2A19, Read/Notify)
    public static let batteryLevel = "2A19"

    /// Device Information Service (0x180A)
    public static let deviceInformationService = "180A"
    /// Manufacturer Name String (0x2A29, Read)
    public static let manufacturerName = "2A29"
    /// Model Number String (0x2A24, Read)
    public static let modelNumber = "2A24"
}

/// Bluetooth SIG Body Sensor Location values for characteristic 0x2A38.
public enum BodySensorLocation: UInt8, Sendable, Equatable {
    case other = 0
    case chest = 1
    case wrist = 2
    case finger = 3
    case hand = 4
    case earLobe = 5
    case foot = 6
}

/// Bluetooth SIG Sensor Contact Status bits (bits 1 and 2 of the 0x2A37 flags byte).
public enum SensorContactStatus: Sendable, Equatable {
    case notSupported
    case supportedNotDetected
    case supportedDetected

    var flagBits: UInt8 {
        switch self {
        case .notSupported:
            return 0b0000_0000
        case .supportedNotDetected:
            return 0b0000_0100
        case .supportedDetected:
            return 0b0000_0110
        }
    }

    init(flags: UInt8) {
        let bits = (flags & 0b0000_0110) >> 1
        switch bits {
        case 0b10:
            self = .supportedNotDetected
        case 0b11:
            self = .supportedDetected
        default:
            self = .notSupported
        }
    }
}

/// Bluetooth SIG Heart Rate Measurement (0x2A37) payload encoder and decoder.
public struct HeartRateMeasurement: Sendable, Equatable {
    public let bpm: UInt16
    public let sensorContact: SensorContactStatus
    public let energyExpendedKJ: UInt16?
    public let rrIntervalsSeconds: [Double]

    public init(
        bpm: UInt16,
        sensorContact: SensorContactStatus = .supportedDetected,
        energyExpendedKJ: UInt16? = nil,
        rrIntervalsSeconds: [Double] = []
    ) {
        self.bpm = bpm
        self.sensorContact = sensorContact
        self.energyExpendedKJ = energyExpendedKJ
        self.rrIntervalsSeconds = rrIntervalsSeconds
    }

    /// Measurement to transmit at `now`: 0 bpm without sensor contact once the last pulse is too old.
    public static func current(bpm: Int, receivedAt: Date, now: Date, staleAfter: TimeInterval) -> HeartRateMeasurement {
        guard bpm > 0, now.timeIntervalSince(receivedAt) <= staleAfter else {
            return HeartRateMeasurement(bpm: 0, sensorContact: .supportedNotDetected)
        }
        return HeartRateMeasurement(bpm: UInt16(clamping: bpm))
    }

    /// Encodes the measurement according to the Bluetooth GATT Heart Rate Service specification.
    public func encode() -> Data {
        var flags: UInt8 = sensorContact.flagBits
        let uses16BitBPM = bpm > UInt16(UInt8.max)
        if uses16BitBPM {
            flags |= 0b0000_0001
        }
        if energyExpendedKJ != nil {
            flags |= 0b0000_1000
        }
        if !rrIntervalsSeconds.isEmpty {
            flags |= 0b0001_0000
        }

        var bytes: [UInt8] = [flags]
        if uses16BitBPM {
            bytes.append(UInt8(bpm & 0x00FF))
            bytes.append(UInt8((bpm >> 8) & 0x00FF))
        } else {
            bytes.append(UInt8(bpm))
        }

        if let energy = energyExpendedKJ {
            bytes.append(UInt8(energy & 0x00FF))
            bytes.append(UInt8((energy >> 8) & 0x00FF))
        }

        for interval in rrIntervalsSeconds {
            let clamped = max(0.0, min(interval, Double(UInt16.max) / 1024.0))
            let ticks = UInt16((clamped * 1024.0).rounded())
            bytes.append(UInt8(ticks & 0x00FF))
            bytes.append(UInt8((ticks >> 8) & 0x00FF))
        }

        return Data(bytes)
    }

    /// Decodes a Bluetooth GATT Heart Rate Measurement (0x2A37) payload.
    public static func decode(_ data: Data) -> HeartRateMeasurement? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }

        let flags = bytes[0]
        let uses16BitBPM = (flags & 0b0000_0001) != 0
        let contact = SensorContactStatus(flags: flags)
        let hasEnergy = (flags & 0b0000_1000) != 0
        let hasRR = (flags & 0b0001_0000) != 0

        var index = 1
        let bpm: UInt16
        if uses16BitBPM {
            guard bytes.count >= index + 2 else { return nil }
            bpm = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            index += 2
        } else {
            bpm = UInt16(bytes[index])
            index += 1
        }

        var energy: UInt16?
        if hasEnergy {
            guard bytes.count >= index + 2 else { return nil }
            energy = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            index += 2
        }

        var rrIntervals: [Double] = []
        if hasRR {
            let remaining = bytes.count - index
            guard remaining >= 2, remaining % 2 == 0 else { return nil }
            while index + 1 < bytes.count {
                let ticks = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                rrIntervals.append(Double(ticks) / 1024.0)
                index += 2
            }
        }

        return HeartRateMeasurement(
            bpm: bpm,
            sensorContact: contact,
            energyExpendedKJ: energy,
            rrIntervalsSeconds: rrIntervals
        )
    }
}

/// Encodes a battery percentage (0...100) for Bluetooth Battery Level (0x2A19).
public enum BatteryLevelEncoder {
    public static func encode(percent: Int) -> Data {
        let clamped = max(0, min(100, percent))
        return Data([UInt8(clamped)])
    }

    public static func percent(fromFraction fraction: Float) -> Int? {
        guard fraction >= 0 else { return nil }
        return max(0, min(100, Int((fraction * 100.0).rounded())))
    }
}
