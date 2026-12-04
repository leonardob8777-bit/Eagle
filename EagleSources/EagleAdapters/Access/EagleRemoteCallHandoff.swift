import Foundation

#if !DISABLE_REMOTECALL
/// Moves one mutable native session across a GCD boundary. Only the box is
/// shared; taking its contents removes the reference under a lock. Callers
/// must detach a stored session before handing it to a worker, or hold the
/// daemon lifecycle reservation while borrowing SpringBoard's session.
nonisolated final class EagleRemoteCallHandoff: @unchecked Sendable {
    private let lock = NSLock()
    private var session: RemoteCall?

    init(_ session: RemoteCall?) {
        self.session = session
    }

    func take() -> RemoteCall? {
        lock.lock()
        defer { lock.unlock() }
        let result = session
        session = nil
        return result
    }
}
#endif
