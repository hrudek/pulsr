import Foundation

/// Limits how long the direct broadcast may take to start. The time the user needs for the system's
/// Bluetooth permission prompt does not count; the full limit starts once the permission is decided.
public struct DirectStartTimeout: Sendable, Equatable {
    private let limit: TimeInterval
    private var deadline: TimeInterval?

    public init(limit: TimeInterval) {
        self.limit = limit
    }

    public mutating func reset() {
        deadline = nil
    }

    /// Called repeatedly while the broadcast is starting; `now` is a monotonic time in seconds.
    public mutating func hasExpired(at now: TimeInterval, isPermissionPending: Bool) -> Bool {
        guard !isPermissionPending else {
            deadline = nil
            return false
        }
        guard let deadline else {
            deadline = now + limit
            return false
        }
        return now >= deadline
    }
}
