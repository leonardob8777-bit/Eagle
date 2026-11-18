import Foundation

/// A process-lifetime lock. Only a new app run creates an unlocked value;
/// subsequent failures may update the diagnostic but cannot clear the lock.
nonisolated struct EagleRemoteCallSafetyState {
    private(set) var reason: String?

    var isLocked: Bool { reason != nil }

    mutating func lock(reason: String) {
        self.reason = reason
    }
}
