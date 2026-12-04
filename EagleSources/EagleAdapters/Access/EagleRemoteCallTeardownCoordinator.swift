import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallTeardownHost: AnyObject, Sendable {
    var rcready: Bool { get set }
    var rcrunning: Bool { get set }
    var rcLastError: String? { get set }

    func logmsg(_ message: String)
    func quarantineRemoteCall(reason: String)
}

/// Owns the asynchronous teardown of a managed SpringBoard session.
/// The host publishes status and applies the safety lock on the main thread.
@MainActor
struct EagleRemoteCallTeardownCoordinator {
    private let factory = EagleRemoteCallFactory()

    func destroy(
        admission: EagleRemoteCallAdmission,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallTeardownHost,
        completion: (() -> Void)?
    ) {
        guard admission.allowsDestroy else {
            host.rcLastError = "A serialized or quarantined RemoteCall operation is still running"
            completion?()
            return
        }

        let generation = store.advanceGeneration()
        guard host.rcready || store.session != nil else {
            host.rcready = false
            completion?()
            return
        }

        host.logmsg("destroying remote call session...")
        let handoff = EagleRemoteCallHandoff(store.detachSession())
        let factory = self.factory
        host.rcready = false
        host.rcrunning = true

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let session = handoff.take()
            let result = factory.destroy(session)
            let failedHandoff = result != 0 ? EagleRemoteCallHandoff(session) : nil

            DispatchQueue.main.async { [weak host] in
                defer { completion?() }
                if result != 0 {
                    if let session = failedHandoff?.take() {
                        store.retainQuarantinedSession(session)
                    }
                    host?.quarantineRemoteCall(reason: "Remote session teardown did not finish safely")
                    host?.logmsg("remote call cleanup failed; further changes are locked")
                    return
                }
                guard let host else { return }
                guard store.isCurrent(generation: generation) else {
                    host.logmsg("ignored stale remote call teardown result")
                    return
                }

                host.rcrunning = false
                host.logmsg("remote call session destroyed")
            }
        }
    }
}
#endif
