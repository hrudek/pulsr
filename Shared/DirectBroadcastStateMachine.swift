import Foundation

public enum DirectBroadcastFailure: Sendable, Equatable {
    /// watchOS did not let the app create or use the peripheral-role objects.
    case peripheralRoleUnavailable(String)
    case bluetoothUnsupported
    case bluetoothUnauthorized
    case serviceRejected(String)
    case advertisingRejected(String)
    /// CoreBluetooth never confirmed that advertising started.
    case timedOut
}

public enum DirectBroadcastPhase: Sendable, Equatable {
    case idle
    case preparing
    case bluetoothOff
    case searching
    case connected(subscribers: Int)
    case failed(DirectBroadcastFailure)
}

/// Decides what the Watch's direct heart rate broadcast does next, independent of CoreBluetooth.
public struct DirectBroadcastStateMachine: Sendable, Equatable {
    public enum Event: Sendable, Equatable {
        case start
        case stop
        case availabilityChanged(BluetoothAvailability)
        case serviceAdded(uuid: String, error: String?)
        case advertisingStarted(error: String?)
        case peripheralRoleFailed(String)
        case subscribed(UUID)
        case unsubscribed(UUID)
        case startTimedOut
    }

    public enum Action: Sendable, Equatable {
        case publishServices
        case startAdvertising
        case tearDown
    }

    public private(set) var phase: DirectBroadcastPhase = .idle

    private let serviceUUIDs: Set<String>
    private var pendingServices: Set<String> = []
    private var subscribers: Set<UUID> = []

    public init(profile: HeartRateGATTProfile) {
        serviceUUIDs = Set(profile.services.map(\.uuid))
    }

    /// True between `start` and `stop` or a failure.
    public var isActive: Bool {
        switch phase {
        case .idle, .failed: false
        case .preparing, .bluetoothOff, .searching, .connected: true
        }
    }

    public mutating func handle(_ event: Event) -> [Action] {
        if event == .start {
            guard !isActive else { return [] }
            phase = .preparing
            return []
        }
        guard isActive else {
            if event == .stop { phase = .idle }
            return []
        }

        switch event {
        case .start:
            return []
        case .stop:
            return end(in: .idle)
        case .availabilityChanged(let availability):
            return handleAvailability(availability)
        case .serviceAdded(let uuid, let error):
            if let error, uuid == PulsrBluetoothUUID.heartRateService {
                return end(in: .failed(.serviceRejected(error)))
            }
            // Bike computers need only 0x180D; a rejected battery or device information service is tolerated.
            guard pendingServices.remove(uuid) != nil, pendingServices.isEmpty else { return [] }
            return [.startAdvertising]
        case .advertisingStarted(let error):
            if let error { return end(in: .failed(.advertisingRejected(error))) }
            guard phase == .preparing else { return [] }
            phase = .searching
            return []
        case .peripheralRoleFailed(let detail):
            return end(in: .failed(.peripheralRoleUnavailable(detail)))
        case .subscribed(let central):
            subscribers.insert(central)
            phase = .connected(subscribers: subscribers.count)
            return []
        case .unsubscribed(let central):
            guard subscribers.remove(central) != nil else { return [] }
            guard subscribers.isEmpty else {
                phase = .connected(subscribers: subscribers.count)
                return []
            }
            phase = .preparing
            return [.startAdvertising]
        case .startTimedOut:
            guard phase == .preparing else { return [] }
            return end(in: .failed(.timedOut))
        }
    }

    private mutating func handleAvailability(_ availability: BluetoothAvailability) -> [Action] {
        subscribers = []
        pendingServices = []
        switch availability {
        case .poweredOn:
            phase = .preparing
            pendingServices = serviceUUIDs
            return [.publishServices]
        case .poweredOff:
            phase = .bluetoothOff
            return []
        case .unknown, .resetting:
            phase = .preparing
            return []
        case .unsupported:
            return end(in: .failed(.bluetoothUnsupported))
        case .unauthorized:
            return end(in: .failed(.bluetoothUnauthorized))
        }
    }

    private mutating func end(in phase: DirectBroadcastPhase) -> [Action] {
        self.phase = phase
        subscribers = []
        pendingServices = []
        return [.tearDown]
    }
}
