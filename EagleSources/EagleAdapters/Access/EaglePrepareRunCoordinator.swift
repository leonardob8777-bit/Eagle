import Foundation

@MainActor
protocol EaglePrepareRunHost: AnyObject, Sendable {
    var dsrunning: Bool { get set }
    var dsready: Bool { get set }
    var dsfailed: Bool { get set }
    var dsprogress: Double { get set }
    var kernbase: UInt64 { get set }
    var kernslide: UInt64 { get set }
    func logmsg(_ message: String)
    func installPrepareEngine(_ engine: any EaglePrepareEngine)
    func flushPrepareDiagnostics()
    nonisolated func enqueueDSLog(_ message: String)
    nonisolated func enqueueDSProgress(_ progress: Double)
    #if !DISABLE_REMOTECALL
    func quarantineRemoteCall(reason: String)
    #endif
}

/// Runs one already-admitted Prepare attempt. Old-session cleanup must finish
/// before the engine changes shared state. Every journal event uses this
/// attempt's captured identifier, including its verified result.
@MainActor
struct EaglePrepareRunCoordinator {
    func start(
        engine: any EaglePrepareEngine,
        previousSession: RemoteCall?,
        attemptID: String?,
        nativeLeaseToken: UInt64,
        store: EagleRemoteCallSessionStore,
        host: any EaglePrepareRunHost,
        completion: ((Bool) -> Void)?
    ) {
        #if !DISABLE_REMOTECALL
        let remoteFactoryAdapter = EagleRemoteCallFactory()
        let previousHandoff = EagleRemoteCallHandoff(previousSession)
        #endif

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            #if !DISABLE_REMOTECALL
            // Finish the old transport before Prepare changes shared kernel
            // state. Previously these ran on two unrelated global workers.
            if let previousSession = previousHandoff.take() {
                EaglePrepareAttemptJournal.mark(
                    attemptID,
                    stage: .armed,
                    detail: "cleaning previous remote session before \(engine.identifier)"
                )
                if remoteFactoryAdapter.destroy(previousSession) != 0 {
                    eagle_rc_lease_abort_prepare(nativeLeaseToken)
                    let failedHandoff = EagleRemoteCallHandoff(previousSession)
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "previous remote session cleanup failed; \(engine.identifier) was not entered"
                    )
                    DispatchQueue.main.async {
                        if let previousSession = failedHandoff.take() {
                            store.retainQuarantinedSession(previousSession)
                        }
                        guard let host else {
                            completion?(false)
                            return
                        }
                        host.dsrunning = false
                        host.dsfailed = true
                        host.quarantineRemoteCall(reason: "Previous remote session could not be cleaned up before Prepare")
                        completion?(false)
                    }
                    return
                }
            }
            // A successful destroy may still leave another native owner or a
            // quarantined session outside the Swift SpringBoard store.
            guard eagle_rc_lease_old_closed(nativeLeaseToken) else {
                eagle_rc_lease_abort_prepare(nativeLeaseToken)
                EaglePrepareAttemptJournal.finish(
                    attemptID,
                    succeeded: false,
                    detail: "native RemoteCall lease remained occupied before \(engine.identifier)"
                )
                DispatchQueue.main.async {
                    guard let host else {
                        completion?(false)
                        return
                    }
                    host.dsrunning = false
                    host.dsfailed = true
                    host.quarantineRemoteCall(reason: "Native RemoteCall session remained active before Prepare")
                    completion?(false)
                }
                return
            }
            #endif
            DispatchQueue.main.async {
                guard let host else {
                    #if !DISABLE_REMOTECALL
                    eagle_rc_lease_abort_prepare(nativeLeaseToken)
                    #endif
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "Prepare host disappeared before native activation"
                    )
                    completion?(false)
                    return
                }
                // A future native backend must not replace the old session's
                // primitives or callbacks while RemoteCall teardown still owns
                // them. Keep the selected engine pending until cleanup ends.
                activateAndEnter(
                    engine: engine, attemptID: attemptID,
                    nativeLeaseToken: nativeLeaseToken,
                    host: host, completion: completion
                )
            }
        }
    }

    private func activateAndEnter(
        engine: any EaglePrepareEngine,
        attemptID: String?,
        nativeLeaseToken: UInt64,
        host: any EaglePrepareRunHost,
        completion: ((Bool) -> Void)?
    ) {
        let logPrefix = engine.identifier == EagleLegacyDarkSwordRoute.engineID ? "ds" : engine.identifier
        host.installPrepareEngine(engine)
        engine.configureCallbacks(
            log: { [weak host] message in host?.enqueueDSLog(message) },
            progress: { [weak host] progress in host?.enqueueDSProgress(progress) }
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            #if !DISABLE_REMOTECALL
            guard eagle_rc_lease_bind_worker(nativeLeaseToken) else {
                eagle_rc_lease_abort_prepare(nativeLeaseToken)
                EaglePrepareAttemptJournal.finish(
                    attemptID,
                    succeeded: false,
                    detail: "native Prepare worker could not bind its lease"
                )
                DispatchQueue.main.async {
                    guard let host else {
                        completion?(false)
                        return
                    }
                    host.dsrunning = false
                    host.dsfailed = true
                    host.quarantineRemoteCall(reason: "Native Prepare worker lost its lease")
                    completion?(false)
                }
                return
            }
            #endif
            EaglePrepareAttemptJournal.mark(
                attemptID,
                stage: .darkSwordRunning,
                detail: "\(engine.identifier) native exploit entered"
            )
            let result: Int32
            if let handoff = engine as? any EaglePrepareNativeLeaseHandoff {
                result = handoff.enterNative(underPrepareLease: nativeLeaseToken)
            } else {
                result = engine.enterNative()
            }
            // Verify the primitive while the native worker still owns Prepare.
            // A new RemoteCall cannot begin between entry and verification.
            let nativeResult = engine.verifyNativeEntry(returnCode: result)
            #if !DISABLE_REMOTECALL
            eagle_rc_lease_unbind_worker(nativeLeaseToken)
            #endif

            DispatchQueue.main.async {
                guard let host else {
                    #if !DISABLE_REMOTECALL
                    let closed = Self.finishNativeLease(
                        engine: engine, token: nativeLeaseToken,
                        publishVerifiedPrimitive: false
                    )
                    #else
                    let closed = true
                    #endif
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: closed
                            ? "Prepare host disappeared after native entry"
                            : "Prepare host disappeared and native lease cleanup was uncertain"
                    )
                    completion?(false)
                    return
                }
                host.flushPrepareDiagnostics()
                #if !DISABLE_REMOTECALL
                // Close the gate in the same main-actor callback that publishes
                // the result. No observer sees tentative readiness if closure
                // fails, and this callback cannot be interleaved by UI work.
                guard Self.finishNativeLease(
                    engine: engine, token: nativeLeaseToken,
                    publishVerifiedPrimitive: nativeResult.primitiveVerified
                ) else {
                    host.dsrunning = false
                    host.dsfailed = true
                    host.dsprogress = 1.0
                    host.quarantineRemoteCall(reason: "Native Prepare lease remained occupied after entry")
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "native Prepare lease could not be closed after entry"
                    )
                    completion?(false)
                    return
                }
                #endif
                host.dsrunning = false
                let success = nativeResult.primitiveVerified
                if success {
                    host.dsready = true
                    host.dsfailed = false
                    host.kernbase = nativeResult.kernelBase
                    host.kernslide = nativeResult.kernelSlide
                    host.logmsg("\n(\(logPrefix)) exploit success!")
                    host.logmsg(String(format: "(\(logPrefix)) kernel_base:  0x%llx", host.kernbase))
                    host.logmsg(String(format: "(\(logPrefix)) kernel_slide: 0x%llx\n", host.kernslide))
                    globallogger.log("(\(logPrefix)) exploit success!")
                    globallogger.log(String(format: "(\(logPrefix)) kernel_base:  0x%llx", host.kernbase))
                    globallogger.log(String(format: "(\(logPrefix)) kernel_slide: 0x%llx", host.kernslide))
                    globallogger.divider()
                    EaglePrepareAttemptJournal.mark(
                        attemptID,
                        stage: .darkSwordReady,
                        detail: "\(engine.identifier) kernel primitive verified"
                    )
                } else {
                    host.dsfailed = true
                    host.logmsg("\nexploit failed.\n")
                    globallogger.log("exploit failed.")
                    globallogger.divider()
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "\(engine.identifier) returned without a verified primitive"
                    )
                }
                host.dsprogress = 1.0
                completion?(success)
            }
        }
    }

    nonisolated private static func finishNativeLease(
        engine: any EaglePrepareEngine, token: UInt64,
        publishVerifiedPrimitive: Bool
    ) -> Bool {
        if let handoff = engine as? any EaglePrepareNativeLeaseHandoff {
            return handoff.finishNativePrepareLease(
                token, publishVerifiedPrimitive: publishVerifiedPrimitive
            )
        }
        return eagle_rc_lease_finish_prepare(token)
    }
}
