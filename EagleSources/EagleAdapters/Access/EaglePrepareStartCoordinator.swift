import Foundation

@MainActor
protocol EaglePrepareStartHost: EaglePrepareRunHost, EaglePrepareSubsystemHost {
    var fileopinprogress: Bool { get }
    var rcSafetyReason: String? { get }
    var rcLastError: String? { get set }
    var rcready: Bool { get set }
    var rcfailed: Bool { get set }
    var dsattempted: Bool { get set }
    var kaccessready: Bool { get set }
    var kaccesserror: String? { get set }
    var testresult: String? { get set }
    var log: String { get set }
    func installPrepareAttempt(_ attemptID: String?)
}

/// Admits and stages one Prepare attempt before handing it to the execution
/// coordinator. Compatibility selection and the private lab journal policy are
/// preserved; a rejected request never resets state or starts a new journal.
@MainActor
struct EaglePrepareStartCoordinator {
    func start(
        admission: EagleRemoteCallAdmission,
        store: EagleRemoteCallSessionStore,
        host: any EaglePrepareStartHost,
        onAdmitted: (EagleAccessRoute) -> Bool = { _ in true },
        completion: ((Bool) -> Void)?
    ) {
        // A previous VFS or sandbox worker still owns native state until its
        // completion arrives. Resetting flags while it runs would let that
        // stale result mark a new Prepare attempt ready.
        guard !host.dsrunning, !host.vfsrunning, !host.sbxrunning,
              !host.fileopinprogress else {
            completion?(false)
            return
        }
        #if !DISABLE_REMOTECALL
        guard admission.allowsPrepare else {
            host.rcLastError = host.rcSafetyReason ??
                "Finish or reopen Eagle before running Prepare again"
            completion?(false)
            return
        }
        #endif
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let machine = devicemachine()
        let systemBuild = eagleSystemBuild()?.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = EagleAccessContext(version: version, machine: machine, systemBuild: systemBuild)
        guard let accessRoute = EagleAccessComposition.select(for: context) else {
            let support = eagleSupportAssessment(version: version, machine: machine, systemBuild: systemBuild)
            globallogger.log("(prepare) no access route: \(support.reason.rawValue)")
            completion?(false)
            return
        }
        guard let engine = EaglePrepareEngineRegistry.make(for: accessRoute) else {
            globallogger.log("(prepare) \(accessRoute.engineID) route has no full Prepare engine")
            completion?(false)
            return
        }

        #if !DISABLE_REMOTECALL
        // The native registry sees RemoteCall sessions that are not in the
        // SpringBoard store (OTA, Screen Time and daemon workers). Reserve
        // Prepare before resetting readiness or detaching the old session.
        let previousIdentity = store.session.map { Unmanaged.passUnretained($0).toOpaque() }
        let nativeLeaseToken = eagle_rc_lease_try_prepare(previousIdentity)
        guard nativeLeaseToken != 0 else {
            host.rcLastError = "Native RemoteCall work is active or unsafe; finish it or reopen Eagle before Prepare"
            completion?(false)
            return
        }
        #else
        let nativeLeaseToken: UInt64 = 0
        #endif

        // Native admission and route selection must precede writes to the
        // global C offset table, including a rejected or foreign lease.
        guard onAdmitted(accessRoute) else {
            #if !DISABLE_REMOTECALL
            // No old session has been detached and no native worker has been
            // bound yet. Release the lease without poisoning the process.
            eagle_rc_lease_abort_prepare(nativeLeaseToken)
            #endif
            completion?(false)
            return
        }
        resetSubsystemState(host: host)
        #if !DISABLE_REMOTECALL
        let previousRemoteCallSession = detachRemoteState(store: store, host: host)
        #else
        let previousRemoteCallSession: RemoteCall? = nil
        #endif

        let route = eaglePrepareExecutionRoute(
            version: version,
            machine: machine,
            systemBuild: systemBuild
        )
        let attemptID: String?
        if route == .a18KernelStageLab {
            // The private lab owns its deliberately one-shot journal record.
            // Do not replace it with the rolling public-attempt record.
            attemptID = nil
        } else {
            attemptID = EaglePrepareAttemptJournal.beginLatest(
                route: accessRoute.engineID == EagleLegacyDarkSwordRoute.engineID
                    ? route.rawValue : "\(accessRoute.engineID)-full-prepare",
                machine: machine,
                systemBuild: systemBuild.flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
            )
        }
        host.installPrepareAttempt(attemptID)
        host.dsrunning = true
        host.dsready = false
        host.dsfailed = false
        host.dsattempted = true
        host.dsprogress = 0.0
        host.log = ""

        EaglePrepareRunCoordinator().start(
            engine: engine, previousSession: previousRemoteCallSession,
            attemptID: attemptID, nativeLeaseToken: nativeLeaseToken,
            store: store, host: host,
            completion: completion
        )
    }

    private func resetSubsystemState(host: any EaglePrepareStartHost) {
        host.kaccessready = false
        host.kaccesserror = nil
        host.testresult = nil
        host.vfsready = false
        host.vfsattempted = false
        host.vfsfailed = false
        host.vfsrunning = false
        host.vfsprogress = 0.0
        host.sbxready = false
        host.sbxattempted = false
        host.sbxfailed = false
        host.sbxrunning = false
        host.kernbase = 0
        host.kernslide = 0
    }

    #if !DISABLE_REMOTECALL
    private func detachRemoteState(
        store: EagleRemoteCallSessionStore,
        host: any EaglePrepareStartHost
    ) -> RemoteCall? {
        store.advanceGeneration()
        let previousSession = store.detachSession()
        host.rcready = false
        host.rcfailed = false
        host.rcLastError = nil
        store.resetTransientLifecycle()
        return previousSession
    }
    #endif
}
