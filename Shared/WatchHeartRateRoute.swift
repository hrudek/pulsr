import Foundation

/// How the Apple Watch delivers heart rate to the bike computer.
public enum HeartRatePath: String, Sendable, CaseIterable, Equatable {
    case viaPhone
    case direct

    /// Kept apart from `PulsrSettings`, which the iPhone overwrites when it syncs.
    static let defaultsKey = "pulsr.watch.heartRatePath"

    public static func load(from defaults: UserDefaults) -> HeartRatePath {
        defaults.string(forKey: defaultsKey).flatMap(HeartRatePath.init) ?? .viaPhone
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

/// Decides which path the running Watch session uses. A session can move from direct to the iPhone, never back,
/// and a path chosen during a session applies to the next one.
public struct WatchHeartRateRoute: Sendable, Equatable {
    public enum Origin: Sendable, Equatable {
        case watch
        case phone
    }

    public enum Effect: Sendable, Equatable {
        case stopDirectBroadcast
        case startMirroring
    }

    /// Identifies one session, so work that resumes after an `await` can tell whether it still belongs to it.
    public struct Run: Sendable, Equatable {
        fileprivate let number: Int
    }

    public private(set) var run = Run(number: 0)
    /// `nil` while no session runs.
    public private(set) var active: HeartRatePath?
    /// Why the current session left the direct path, if it did.
    public private(set) var fallbackReason: DirectBroadcastFailure?
    private var hadBikeComputer = false
    private var disconnectedSince: Date?

    public init() {}

    @discardableResult
    public mutating func begin(origin: Origin, chosen: HeartRatePath) -> Run {
        let next = Run(number: run.number + 1)
        self = WatchHeartRateRoute()
        run = next
        active = origin == .phone ? .viaPhone : chosen
        return next
    }

    /// Path `run` uses now, or `nil` once it was stopped or replaced by a newer session.
    public func path(for run: Run) -> HeartRatePath? {
        run == self.run ? active : nil
    }

    public mutating func end() {
        active = nil
        disconnectedSince = nil
    }

    /// The iPhone launched the Watch app while a session was already running.
    public mutating func phoneRequestedSession() -> [Effect] {
        moveToPhone()
    }

    public mutating func broadcastChanged(to phase: DirectBroadcastPhase, now: Date) -> [Effect] {
        guard active == .direct else { return [] }
        switch phase {
        case .connected:
            hadBikeComputer = true
            disconnectedSince = nil
        case .failed(let failure):
            fallbackReason = failure
            return moveToPhone()
        case .idle, .preparing, .bluetoothOff, .searching:
            if hadBikeComputer, disconnectedSince == nil { disconnectedSince = now }
        }
        return []
    }

    /// Same rule as on iPhone: only after a bike computer was connected and stayed away for the grace period.
    public func shouldAutoStop(at now: Date, settings: PulsrSettings) -> Bool {
        guard active == .direct, settings.autoStopOnDisconnect, let disconnectedSince else { return false }
        return now.timeIntervalSince(disconnectedSince) >= Double(settings.disconnectGraceSeconds)
    }

    private mutating func moveToPhone() -> [Effect] {
        guard active == .direct else { return [] }
        active = .viaPhone
        disconnectedSince = nil
        return [.stopDirectBroadcast, .startMirroring]
    }
}
