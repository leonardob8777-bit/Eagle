import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallFreshSessionHost: AnyObject, Sendable {
    var dsready: Bool { get }
    var rcSafetyLocked: Bool { get }
    var rcSafetyReason: String? { get }
    var rcrunning: Bool { get set }
    var rcready: Bool { get set }
    var rcfailed: Bool { get set }
    var rcLastError: String? { get set }
    var sbProc: RemoteCall? { get set }
    func logmsg(_ message: String)
    func quarantineRemoteCall(reason: String)
}

/// Main-thread-owned state for one asynchronous RemoteCall preparation. A
/// reference token avoids sharing a stack `Bool` between timeout and late
/// completion closures and makes stale completions easy to identify.
@MainActor
private final class EagleRemoteCallPreparationState {
    let generation: UInt64
    let process: String
    let startedAt = Date()
    var completed = false

    init(generation: UInt64, process: String) {
        self.generation = generation
        self.process = process
    }
}

/// Serializes teardown and fresh initialization, owns the deadline and rejects
/// late candidates. The host retains app presentation and the session safety lock.
@MainActor
struct EagleRemoteCallFreshSessionCoordinator {
    private let factory = EagleRemoteCallFactory()
    private let validator = EagleRemoteCallSessionValidator()

    func start(
        process: String,
        migbypass: Bool,
        timeout: TimeInterval,
        admission: EagleRemoteCallAdmission,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallFreshSessionHost,
        isAppActive: Bool,
        completion: @escaping (RemoteCall?, String?) -> Void
    ) {
        guard host.dsready else {
            completion(nil, "Eagle access is not ready")
            return
        }
        guard isAppActive else {
            completion(nil, "Return to Eagle before applying a change")
            return
        }
        guard !host.rcSafetyLocked else {
            completion(
                nil,
                host.rcSafetyReason ?? "RemoteCall is safety locked for this app run"
            )
            return
        }
        guard admission.allowsFreshSession else {
            completion(nil, "Another RemoteCall lifecycle operation is still running")
            return
        }

        store.beginFreshSession()
        host.rcrunning = true
        host.rcready = false
        host.rcfailed = false
        host.rcLastError = nil
        let generation = store.advanceGeneration()
        let preparation = EagleRemoteCallPreparationState(
            generation: generation,
            process: process
        )
        let previousHandoff = EagleRemoteCallHandoff(store.detachSession())
        let factory = self.factory
        let validator = self.validator

        func complete(_ session: RemoteCall?, _ error: String?) {
            precondition(Thread.isMainThread)
            guard !preparation.completed else {
                if let session {
                    discard(session, store: store, host: host)
                }
                return
            }
            preparation.completed = true
            store.endFreshSession()
            host.rcrunning = false
            let elapsed = Date().timeIntervalSince(preparation.startedAt)
            if let session {
                host.sbProc = session
                host.rcready = true
                host.rcfailed = false
                host.rcLastError = nil
            } else {
                host.rcready = false
                host.rcfailed = true
                host.rcLastError = error
            }
            host.logmsg(
                String(
                    format: "remote call preparation finished on %@ in %.3fs (%@)",
                    preparation.process,
                    elapsed,
                    session == nil ? "failed" : "ready"
                )
            )
            completion(session, error)
        }

        store.registerFreshSessionCancellation { reason in
            guard !preparation.completed else { return }
            preparation.completed = true
            // Quarantine already ended this attempt and published its safety
            // state. Notify the waiter without rewriting a newer generation.
            completion(nil, reason)
        }

        let deadline = max(4, timeout)
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { [weak host] in
            guard let host,
                  store.isCurrent(generation: generation),
                  !preparation.completed else { return }
            let reason = "Fresh SpringBoard session timed out after \(Int(deadline)) seconds"
            store.advanceGeneration()
            // A timeout does not cancel Objective-C/native work. Keep all
            // retries locked for this process; a late candidate is discarded
            // by the generation check and can never become the active session.
            host.quarantineRemoteCall(reason: reason)
            complete(nil, reason)
        }

        host.logmsg("preparing a fresh remote call session on \(process)...")
        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let previousSession = previousHandoff.take()
            let cleanupResult = factory.destroy(previousSession)
            let failedHandoff = cleanupResult != 0 ? EagleRemoteCallHandoff(previousSession) : nil
            DispatchQueue.main.async {
                if cleanupResult != 0 {
                    if let previousSession = failedHandoff?.take() {
                        // A timeout or generation change can finish the app
                        // callback while native teardown is still running.
                        // Keep a failed object without publishing it for calls.
                        store.retainQuarantinedSession(previousSession)
                    }
                    if let host, !host.rcSafetyLocked {
                        host.quarantineRemoteCall(reason: "Previous remote session cleanup failed")
                    }
                }
                guard let host,
                      store.isCurrent(generation: generation),
                      !preparation.completed else { return }
                guard cleanupResult == 0 else {
                    let reason = "Previous remote session cleanup failed"
                    complete(nil, reason)
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async { [weak host] in
                    let candidateHandoff = EagleRemoteCallHandoff(
                        factory.make(process: process, migbypass: migbypass)
                    )
                    DispatchQueue.main.async {
                        let candidate = candidateHandoff.take()
                        guard let host,
                              store.isCurrent(generation: generation),
                              !preparation.completed else {
                            if let candidate {
                                discard(candidate, store: store, host: host)
                            }
                            return
                        }
                        if let candidate,
                           let issue = validator.issue(
                            candidate,
                            process: process
                        ) {
                            host.logmsg("fresh remote call verification failed on \(process): \(issue)")
                            host.quarantineRemoteCall(reason: issue)
                            discard(candidate, store: store, host: host)
                            complete(nil, issue)
                        } else if let candidate {
                            host.logmsg("fresh remote call initialized on \(process)")
                            complete(candidate, nil)
                        } else {
                            let detail = factory.lastError()
                            let error: String
                            if let detail, !detail.isEmpty {
                                error = detail
                            } else {
                                error = "Fresh RemoteCall initialization failed on \(process)"
                            }
                            host.logmsg(error)
                            complete(nil, error)
                        }
                    }
                }
            }
        }
    }

    private func discard(
        _ session: RemoteCall,
        store: EagleRemoteCallSessionStore,
        host: (any EagleRemoteCallFreshSessionHost)?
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
