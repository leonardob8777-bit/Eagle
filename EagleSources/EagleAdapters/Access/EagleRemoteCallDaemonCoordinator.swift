import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallDaemonHost: AnyObject, Sendable {
    var fileopinprogress: Bool { get }
    var dsready: Bool { get }
    var rcSafetyLocked: Bool { get }
    var sbProc: RemoteCall? { get }
    var rcrunning: Bool { get set }
    var rcLastError: String? { get set }

    func logmsg(_ message: String)
}

/// Serializes daemon startup on the shared session store. Daemon callbacks
/// still run on the worker and can finish using their session before the next
/// request starts. The host owns the published app state.
@MainActor
struct EagleRemoteCallDaemonCoordinator {
    private let factory = EagleRemoteCallFactory()

    func submit(
        _ request: EagleRemoteCallDaemonRequest,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallDaemonHost
    ) {
        guard !host.fileopinprogress, host.dsready, !host.rcSafetyLocked, host.sbProc != nil else {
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

        start(request, store: store, host: host)
    }

    private func start(
        _ request: EagleRemoteCallDaemonRequest,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallDaemonHost
    ) {
        guard host.dsready, !host.rcrunning, !host.rcSafetyLocked, let springBoard = host.sbProc else {
            request.completion?(nil)
            return
        }

        store.beginDaemon()
        host.rcrunning = true
        host.logmsg("initializing remote call on \(request.process)...")
        let factory = self.factory

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            factory.wakeIfNeeded(
                session: springBoard,
                serviceName: request.serviceName,
                framework: request.framework,
                process: request.process
            )

            let session = factory.make(process: request.process, migbypass: request.migbypass)
            let initError = factory.lastError()
            request.completion?(session)

            DispatchQueue.main.async { [weak host] in
                guard let host else { return }
                if session != nil {
                    host.logmsg("remote call initialized on \(request.process)")
                } else if let error = initError, !error.isEmpty {
                    host.logmsg("remote call init failed on \(request.process): \(error)")
                } else {
                    host.logmsg("remote call init failed on \(request.process)")
                }

                host.rcrunning = false
                store.endDaemon()

                if let next = store.dequeueDaemon() {
                    start(next, store: store, host: host)
                }
            }
        }
    }
}
#endif
