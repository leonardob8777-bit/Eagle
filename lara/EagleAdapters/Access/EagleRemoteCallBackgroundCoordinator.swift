import Foundation

@MainActor
protocol EagleRemoteCallBackgroundHost: AnyObject, Sendable {
    var fileopinprogress: Bool { get }
    var dsrunning: Bool { get }
    var rcrunning: Bool { get }
    var rcSafetyLocked: Bool { get }
    func quarantineRemoteCall(reason: String)
    func rcdestroy(completion: (() -> Void)?)
}

/// Owns foreground/background state and the OS time reservation. Native
/// teardown still crosses the managed teardown facade after work becomes idle.
@MainActor
final class EagleRemoteCallBackgroundCoordinator {
    private let tasks = EagleRemoteBackgroundTasks()
    private var task: EagleRemoteBackgroundTask?
    private var reservationGeneration: UInt64 = 0
    private var cleanupPending = false
    private var isBackgrounded = false

    func appDidEnterBackground(store: EagleRemoteCallSessionStore, host: any EagleRemoteCallBackgroundHost) {
        precondition(Thread.isMainThread)
        isBackgrounded = true
        cleanupPending = true
        if store.session != nil || host.rcrunning || host.dsrunning { begin(store: store, host: host) }
        finishIfIdle(store: store, host: host)
    }

    func appDidBecomeActive(store: EagleRemoteCallSessionStore, host: any EagleRemoteCallBackgroundHost) {
        precondition(Thread.isMainThread)
        isBackgrounded = false
        cleanupPending = false
        finishIfIdle(store: store, host: host)
    }

    func begin(store: EagleRemoteCallSessionStore, host: any EagleRemoteCallBackgroundHost) {
        precondition(Thread.isMainThread)
        guard task == nil else { return }
        reservationGeneration &+= 1
        let generation = reservationGeneration
        task = tasks.begin { [weak self, weak host] in
            guard let self,
                  self.reservationGeneration == generation,
                  self.task != nil else { return }
            if let host {
                // Expiration cannot cancel native work or safely destroy it.
                if host.fileopinprogress || host.dsrunning || host.rcrunning ||
                    store.nativeCallInFlight || store.freshSessionInFlight {
                    host.quarantineRemoteCall(reason: "Background time expired before the remote operation completed")
                }
            }
            self.end()
        }
    }

    private func end() {
        guard let task else { return }
        self.task = nil
        reservationGeneration &+= 1
        tasks.end(task)
    }

    func finishIfIdle(store: EagleRemoteCallSessionStore, host: any EagleRemoteCallBackgroundHost) {
        precondition(Thread.isMainThread)
        guard !host.fileopinprogress, !host.dsrunning, !host.rcrunning,
              !store.freshSessionInFlight, !store.nativeCallInFlight,
              !store.daemonRunning else { return }
        if isBackgrounded, cleanupPending, !host.rcSafetyLocked {
            cleanupPending = false
            // Inspect the stored object even when validation marked it stale.
            if store.session != nil {
                host.rcdestroy { [weak self, weak host] in
                    guard let self, let host else { return }
                    self.finishIfIdle(store: store, host: host)
                }
                return
            }
        }
        end()
    }
}
