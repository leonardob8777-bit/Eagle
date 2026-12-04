import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallDaemonHost: AnyObject, Sendable {
    var fileopinprogress: Bool { get }
    var dsready: Bool { get }
    var rcSafetyLocked: Bool { get }
    var rcready: Bool { get set }
    var sbProc: RemoteCall? { get }
    var rcrunning: Bool { get set }
    var rcLastError: String? { get set }

    func logmsg(_ message: String)
    func quarantineRemoteCall(reason: String)
}

/// Serializes daemon startup on the shared session store. Daemon callbacks
/// still run on the worker and can finish using their session before the next
/// request starts. The host owns the published app state.
@MainActor
struct EagleRemoteCallDaemonCoordinator {
    private let factory = EagleRemoteCallFactory()
    private let validator = EagleRemoteCallSessionValidator()

    func submit(
        _ request: EagleRemoteCallDaemonRequest,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallDaemonHost
    ) {
        guard request.completion != nil else {
            host.rcLastError = "Daemon RemoteCall requires a completion to own its session"
            return
        }
        guard !host.fileopinprogress, host.dsready, host.rcready,
              !host.rcSafetyLocked, host.sbProc != nil else {
            request.completion?(nil)
            return
        }

        guard !store.freshSessionInFlight, !store.nativeCallInFlight else {
            host.rcLastError = "A serialized RemoteCall operation is still running"
            request.completion?(nil)
            return
        }

        if store.daemonRunning {
            store.enqueueDaemon(request)
            host.logmsg("queued remote call daemon session on \(request.process)")
            return
        }

        guard !host.rcrunning else {
            host.rcLastError = "Another RemoteCall operation is still running"
            request.completion?(nil)
            return
        }

        _ = start(request, store: store, host: host)
    }

    private func start(
        _ request: EagleRemoteCallDaemonRequest,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallDaemonHost
    ) -> Bool {
        guard !host.fileopinprogress, host.dsready, host.rcready,
              !host.rcrunning, !host.rcSafetyLocked,
              !store.freshSessionInFlight, !store.nativeCallInFlight,
              let springBoard = host.sbProc else {
            request.completion?(nil)
            return false
        }
        if let issue = validator.issue(springBoard, process: "SpringBoard") {
            host.rcLastError = issue
            host.rcready = false
            host.logmsg("daemon RemoteCall rejected stale SpringBoard session: \(issue)")
            request.completion?(nil)
            return false
        }

        store.beginDaemon()
        host.rcrunning = true
        host.logmsg("initializing remote call on \(request.process)...")
        let factory = self.factory
        let validator = self.validator
        let coordinator = self
        let generation = store.generation
        let springBoardIdentity = ObjectIdentifier(springBoard)
        let springBoardHandoff = EagleRemoteCallHandoff(springBoard)

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let borrowedSpringBoard = springBoardHandoff.take()
            let wakeIssue: String?
            if let borrowedSpringBoard {
                factory.wakeIfNeeded(
                    session: borrowedSpringBoard,
                    serviceName: request.serviceName,
                    framework: request.framework,
                    process: request.process
                )
                wakeIssue = validator.issue(borrowedSpringBoard, process: "SpringBoard")
            } else {
                wakeIssue = "SpringBoard RemoteCall handoff was unavailable"
            }
            let session = wakeIssue == nil
                ? factory.make(process: request.process, migbypass: request.migbypass)
                : nil
            let initError = factory.lastError()
            let sessionIssue = session.flatMap { validator.issue($0, process: request.process) }
            // A background expiry can advance the lifecycle while native
            // initialization is still running. Never hand that late object
            // to a caller, even if construction itself succeeded.
            let stillOwned = DispatchQueue.main.sync { [weak host] in
                guard let host else { return false }
                return store.isCurrent(generation: generation) &&
                    store.daemonRunning && host.rcrunning && host.rcready &&
                    !host.rcSafetyLocked &&
                    host.sbProc.map(ObjectIdentifier.init) == springBoardIdentity
            }
            let mayDeliver = session != nil && wakeIssue == nil && sessionIssue == nil && stillOwned
            var cleanupFailed: RemoteCall?
            if !mayDeliver, let session, factory.destroy(session) != 0 {
                cleanupFailed = session
            }
            if let cleanupFailed {
                let failedHandoff = EagleRemoteCallHandoff(cleanupFailed)
                DispatchQueue.main.async { [weak host] in
                    if let cleanupFailed = failedHandoff.take() {
                        store.retainQuarantinedSession(cleanupFailed)
                        host?.quarantineRemoteCall(reason: "Discarded daemon session cleanup failed")
                    }
                }
            }
            if let wakeIssue {
                DispatchQueue.main.async { [weak host] in
                    host?.quarantineRemoteCall(reason: "SpringBoard daemon wake failed: \(wakeIssue)")
                }
            }
            request.completion?(mayDeliver ? session : nil)

            DispatchQueue.main.async { [weak host] in
                if let host {
                    if !stillOwned && !host.rcSafetyLocked {
                        host.quarantineRemoteCall(reason: "Daemon RemoteCall ownership changed before delivery")
                    }
                    if mayDeliver {
                        host.logmsg("remote call initialized on \(request.process)")
                    } else if let issue = wakeIssue ?? sessionIssue {
                        host.rcLastError = issue
                        host.logmsg("remote call rejected on \(request.process): \(issue)")
                    } else if !stillOwned {
                        host.logmsg("discarded late remote call session on \(request.process)")
                    } else if let error = initError, !error.isEmpty {
                        host.rcLastError = error
                        host.logmsg("remote call init failed on \(request.process): \(error)")
                    } else {
                        host.logmsg("remote call init failed on \(request.process)")
                    }
                    if store.isCurrent(generation: generation) {
                        host.rcrunning = false
                    }
                }
                store.endDaemon()
                // A safety lock or stale session can invalidate every queued
                // request. Deliver failure to each waiter instead of leaving
                // a callback stranded behind the first rejected request.
                if let host {
                    while let next = store.dequeueDaemon() {
                        if coordinator.start(next, store: store, host: host) { break }
                    }
                } else {
                    while let next = store.dequeueDaemon() {
                        next.completion?(nil)
                    }
                }
            }
        }
        return true
    }
}
#endif
