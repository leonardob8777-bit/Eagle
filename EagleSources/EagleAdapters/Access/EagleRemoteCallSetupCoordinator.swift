import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallSetupHost: AnyObject, Sendable {
    var fileopinprogress: Bool { get }
    var dsready: Bool { get }
    var rcSafetyLocked: Bool { get }
    var rcSafetyReason: String? { get }
    var rcLastError: String? { get set }
    var rcrunning: Bool { get set }
    var rcready: Bool { get set }
    var sbProc: RemoteCall? { get set }
    func logmsg(_ message: String)
    func quarantineRemoteCall(reason: String)
}

/// Owns ordinary session admission, reuse and serialized repair. The host
/// publishes app state; the factory retains the existing native transport.
@MainActor
struct EagleRemoteCallSetupCoordinator {
    private let factory = EagleRemoteCallFactory()
    private let validator = EagleRemoteCallSessionValidator()

    func start(
        process: String,
        migbypass: Bool,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallSetupHost,
        isAppActive: @escaping @MainActor () -> Bool,
        completion: ((Bool) -> Void)?
    ) {
        let factory = self.factory
        let coordinator = self
        guard !host.fileopinprogress else { completion?(false); return }
        guard isAppActive() else {
            completion?(false)
            return
        }
        guard host.dsready else {
            completion?(false)
            return
        }
        guard !host.rcSafetyLocked else {
            host.rcLastError = host.rcSafetyReason ?? "RemoteCall is safety locked for this app run"
            completion?(false)
            return
        }
        guard !host.rcrunning, !store.freshSessionInFlight,
              !store.nativeCallInFlight else {
            host.rcLastError = "Another RemoteCall operation is still running"
            completion?(false)
            return
        }
        if host.rcready, host.sbProc != nil {
            if let issue = validator.issue(host.sbProc, process: process) {
                host.rcLastError = issue
                host.logmsg("discarding stale remote call session: \(issue)")
                let repairGeneration = store.advanceGeneration()
                let staleHandoff = EagleRemoteCallHandoff(host.sbProc)
                host.sbProc = nil
                host.rcready = false
                host.rcrunning = true
                DispatchQueue.global(qos: .utility).async { [weak host] in
                    let staleSession = staleHandoff.take()
                    let cleanupResult = factory.destroy(staleSession)
                    let failedHandoff = cleanupResult != 0 ? EagleRemoteCallHandoff(staleSession) : nil
                    DispatchQueue.main.async {
                        if cleanupResult != 0 {
                            if let staleSession = failedHandoff?.take() {
                                store.retainQuarantinedSession(staleSession)
                            }
                            host?.quarantineRemoteCall(reason: "Stale remote session cleanup failed")
                            completion?(false)
                            return
                        }
                        guard let host else {
                            completion?(false)
                            return
                        }
                        guard store.isCurrent(generation: repairGeneration) else {
                            completion?(false)
                            return
                        }
                        host.rcrunning = false
                        coordinator.start(
                            process: process,
                            migbypass: migbypass,
                            store: store, host: host, isAppActive: isAppActive,
                            completion: completion
                        )
                    }
                }
                return
            }
            completion?(true)
            return
        }
        if host.rcready {
            host.rcready = false
        }
        // Repair split state left by an interrupted RemoteCall lifecycle before
        // creating another session. Never overwrite a live object and leak its
        // exception ports/thread state.
        if let staleSession = store.session {
            let staleHandoff = EagleRemoteCallHandoff(staleSession)
            let repairGeneration = store.advanceGeneration()
            host.sbProc = nil
            host.rcready = false
            host.rcrunning = true
            host.logmsg("repairing incomplete remote call session...")
            DispatchQueue.global(qos: .userInitiated).async { [weak host] in
                let staleSession = staleHandoff.take()
                let cleanupResult = factory.destroy(staleSession)
                let failedHandoff = cleanupResult != 0 ? EagleRemoteCallHandoff(staleSession) : nil
                DispatchQueue.main.async {
                    if cleanupResult != 0 {
                        if let staleSession = failedHandoff?.take() {
                            store.retainQuarantinedSession(staleSession)
                        }
                        host?.quarantineRemoteCall(reason: "Incomplete remote session cleanup failed")
                        completion?(false)
                        return
                    }
                    guard let host else {
                        completion?(false)
                        return
                    }
                    guard store.isCurrent(generation: repairGeneration) else {
                        completion?(false)
                        return
                    }
                    host.rcrunning = false
                    coordinator.start(
                        process: process,
                        migbypass: migbypass,
                        store: store, host: host, isAppActive: isAppActive,
                        completion: completion
                    )
                }
            }
            return
        }
        host.rcready = false

        host.rcrunning = true
        let generation = store.advanceGeneration()
        host.rcLastError = nil
        host.logmsg("initializing remote call on \(process)...")

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let candidateHandoff = EagleRemoteCallHandoff(
                factory.make(process: process, migbypass: migbypass)
            )

            DispatchQueue.main.async {
                let candidate = candidateHandoff.take()
                guard let host else {
                    if let candidate {
                        coordinator.discard(candidate, store: store, host: nil)
                    }
                    completion?(false)
                    return
                }
                guard store.isCurrent(generation: generation) else {
                    if let candidate {
                        coordinator.discard(candidate, store: store, host: host)
                    }
                    completion?(false)
                    return
                }
                if let candidate,
                   let issue = coordinator.validator.issue(
                    candidate,
                    process: process
                ) {
                    host.rcLastError = issue
                    host.logmsg("remote call verification failed on \(process): \(issue)")
                    host.rcrunning = false
                    host.quarantineRemoteCall(reason: issue)
                    coordinator.discard(candidate, store: store, host: host)
                    completion?(false)
                    return
                }
                host.sbProc = candidate
                let success = candidate != nil
                if success {
                    host.logmsg("remote call initialized on \(process)")
                    host.rcLastError = nil
                    host.rcrunning = false
                    host.rcready = true
                } else {
                    host.logmsg("remote call init failed on \(process)")
                    let error = factory.lastError()
                    host.rcLastError = error
                    if let error, !error.isEmpty {
                        host.logmsg("remote call init failed on \(process): \(error)")
                    } else {
                        host.logmsg("remote call init failed on \(process)")
                    }
                    host.rcrunning = false
                }
                completion?(success)
            }
        }
    }

    private func discard(
        _ session: RemoteCall,
        store: EagleRemoteCallSessionStore,
        host: (any EagleRemoteCallSetupHost)?
    ) {
        let factory = self.factory
        let handoff = EagleRemoteCallHandoff(session)
        DispatchQueue.global(qos: .utility).async { [weak host] in
            let session = handoff.take()
            let result = factory.destroy(session)
            guard result != 0 else { return }
            let failedHandoff = EagleRemoteCallHandoff(session)
            DispatchQueue.main.async {
                if let session = failedHandoff.take() {
                    store.retainQuarantinedSession(session)
                }
                if let host, !host.rcSafetyLocked {
                    host.quarantineRemoteCall(reason: "Discarded remote session cleanup failed")
                }
            }
        }
    }
}
#endif
