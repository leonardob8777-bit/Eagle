import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallSafetyHost: AnyObject {
    var rcrunning: Bool { get set }
    var rcready: Bool { get set }
    var rcfailed: Bool { get set }
    var rcLastError: String? { get set }
    func publishRemoteCallSafetyLock(reason: String)
    func logmsg(_ message: String)
}

/// Invalidates late preparation and locks retry without destroying native work
/// or releasing an exclusive call that may still be unwinding.
@MainActor
struct EagleRemoteCallSafetyCoordinator {
    func quarantine(
        reason: String,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallSafetyHost
    ) {
        let cancelFreshSession = store.takeFreshSessionCancellation()
        store.advanceGeneration()
        store.endFreshSession()
        host.publishRemoteCallSafetyLock(reason: reason)
        host.rcrunning = false
        host.rcready = false
        host.rcfailed = true
        host.rcLastError = reason
        host.logmsg("remote call safety lock: \(reason)")
        // Publish every safety field before waking an awaiting caller. This
        // reports failure only; it neither cancels native work nor unlocks it.
        cancelFreshSession?(reason)
    }
}
#endif
