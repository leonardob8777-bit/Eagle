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
                    detail: "cleaning previous remote session before DarkSword"
                )
                if remoteFactoryAdapter.destroy(previousSession) != 0 {
                    let failedHandoff = EagleRemoteCallHandoff(previousSession)
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "previous remote session cleanup failed; DarkSword was not entered"
                    )
                    DispatchQueue.main.async {
                        if let previousSession = failedHandoff.take() {
                            store.retainQuarantinedSession(previousSession)
                        }
                        guard let host else { return }
                        host.dsrunning = false
                        host.dsfailed = true
                        host.quarantineRemoteCall(reason: "Previous remote session could not be cleaned up before Prepare")
                        completion?(false)
                    }
                    return
                }
            }
            #endif
            EaglePrepareAttemptJournal.mark(
                attemptID,
                stage: .darkSwordRunning,
                detail: "native exploit entered"
            )
            let result = engine.enterNative()

            DispatchQueue.main.async {
                guard let host else { return }
                host.dsrunning = false
                let nativeResult = engine.verifyNativeEntry(returnCode: result)
                let success = nativeResult.primitiveVerified
                if success {
                    host.dsready = true
                    host.dsfailed = false
                    host.kernbase = nativeResult.kernelBase
                    host.kernslide = nativeResult.kernelSlide
                    host.logmsg("\n(ds) exploit success!")
                    host.logmsg(String(format: "(ds) kernel_base:  0x%llx", host.kernbase))
                    host.logmsg(String(format: "(ds) kernel_slide: 0x%llx\n", host.kernslide))
                    globallogger.log("(ds) exploit success!")
                    globallogger.log(String(format: "(ds) kernel_base:  0x%llx", host.kernbase))
                    globallogger.log(String(format: "(ds) kernel_slide: 0x%llx", host.kernslide))
                    globallogger.divider()
                    EaglePrepareAttemptJournal.mark(
                        attemptID,
                        stage: .darkSwordReady,
                        detail: "kernel primitive verified"
                    )
                } else {
                    host.dsfailed = true
                    host.logmsg("\nexploit failed.\n")
                    globallogger.log("exploit failed.")
                    globallogger.divider()
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "DarkSword returned without a verified primitive"
                    )
                }
                host.dsprogress = 1.0
                completion?(success)
            }
        }
    }
}
