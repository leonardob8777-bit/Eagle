import Foundation

@MainActor
protocol EaglePrepareSubsystemHost: AnyObject, Sendable {
    var dsready: Bool { get }
    var hasOffsets: Bool { get }
    var vfsready: Bool { get set }
    var vfsattempted: Bool { get set }
    var vfsfailed: Bool { get set }
    var vfsrunning: Bool { get set }
    var vfsprogress: Double { get set }
    var vfsinitlog: String { get set }
    var sbxready: Bool { get set }
    var sbxattempted: Bool { get set }
    var sbxfailed: Bool { get set }
    var sbxrunning: Bool { get set }
    func logmsg(_ message: String)
}

/// Coordinates post-entry stages through the selected engine. A native return
/// is verified before readiness is published; diagnostic callbacks update UI
/// state only on the main queue.
@MainActor
struct EaglePrepareSubsystemCoordinator {
    func initializeVFS(
        engine: any EaglePrepareEngine,
        host: any EaglePrepareSubsystemHost,
        completion: ((Bool) -> Void)?
    ) {
        guard host.dsready, host.hasOffsets, !host.vfsrunning else {
            completion?(false)
            return
        }
        // A previous successful stage must not stay available while this
        // attempt resets and probes the native VFS session.
        host.vfsready = false
        engine.configureVFSCallbacks(log: { [weak host] message in
            DispatchQueue.main.async {
                host?.vfsinitlog += "(vfs) " + message + "\n"
                host?.logmsg("(vfs) " + message)
            }
        }, progress: { [weak host] progress in
            DispatchQueue.main.async { host?.vfsprogress = progress }
        })
        host.vfsattempted = true
        host.vfsfailed = false
        host.vfsrunning = true
        host.vfsprogress = 0.0

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let r = engine.initializeVFS()
            DispatchQueue.main.async {
                guard let host else {
                    completion?(false)
                    return
                }
                host.vfsready = engine.verifyVFS(returnCode: r)
                if host.vfsready {
                    host.vfsfailed = false
                    host.logmsg("\nvfs ready!\n")
                } else {
                    host.vfsfailed = true
                    host.logmsg("\nvfs init failed.\n")
                }
                host.vfsrunning = false
                host.vfsprogress = 1.0
                completion?(host.vfsready)
            }
        }
    }

    func openSandbox(
        engine: any EaglePrepareEngine,
        attemptID: String?,
        host: any EaglePrepareSubsystemHost,
        completion: ((Bool) -> Void)?
    ) {
        guard host.dsready, host.hasOffsets, !host.sbxrunning else {
            completion?(false)
            return
        }
        host.sbxready = false
        EaglePrepareAttemptJournal.mark(
            attemptID,
            stage: .sandboxOpening,
            detail: "sandbox escape entered"
        )
        host.sbxattempted = true
        host.sbxfailed = false
        host.sbxrunning = true

        engine.configureSandboxCallback(log: { [weak host] message in
            DispatchQueue.main.async { host?.logmsg("(sbx) " + message) }
        })

        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let r = engine.openSandbox()
            DispatchQueue.main.async {
                guard let host else {
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "sandbox host disappeared before verification"
                    )
                    completion?(false)
                    return
                }
                host.sbxready = engine.verifySandbox(returnCode: r)
                if host.sbxready {
                    host.sbxfailed = false
                    host.logmsg("\nsandbox escape ready!\n")
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: true,
                        detail: "kernel primitive, compatibility data, and sandbox verified"
                    )
                } else {
                    host.sbxfailed = true
                    host.logmsg("\nsandbox escape failed.\n")
                    EaglePrepareAttemptJournal.finish(
                        attemptID,
                        succeeded: false,
                        detail: "sandbox escape returned failure"
                    )
                }
                host.sbxrunning = false
                completion?(host.sbxready)
            }
        }
    }
}
