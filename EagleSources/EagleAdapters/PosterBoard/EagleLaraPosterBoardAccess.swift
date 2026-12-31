import Foundation

/// Prepared-sandbox access is captured on MainActor. Workers receive values and
/// generation-bound native callbacks, never a live reference to the manager.
nonisolated struct EagleLaraPosterBoardAccess: EaglePosterBoardAccess {
    let identifier = "lara"
    let sourceCommit = "eagle-owned-lara-posterboard-v2"
    let maximumDescriptorsPerInstall = 64
    private let store: EagleLaraPosterBoardStore
    private let machine: String
    private let build: String
    private let version: String
    private let containers: URL

    init(store: EagleLaraPosterBoardStore, machine: String, build: String, version: String, containers: URL) {
        self.store = store
        self.machine = machine
        self.build = build
        self.version = version
        self.containers = containers
    }

    @MainActor static func capture(manager: EagleAccessManager) -> EagleLaraPosterBoardAccess {
        let machine = devicemachine()
        let build = eagleSystemBuild() ?? "unknown"
        let containers = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application", isDirectory: true)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let context = EagleAccessContext(version: ProcessInfo.processInfo.operatingSystemVersion,
                                         machine: machine, systemBuild: build)
        let route = EagleAccessComposition.select(for: context)
        let prepared = route?.engineID == "lara" && route?.scope == .fullPrepare &&
            manager.preparedEngineIdentifier == "lara" && manager.dsready && manager.hasOffsets &&
            manager.vfsready && manager.sbxready && !manager.dsrunning && !manager.vfsrunning &&
            !manager.sbxrunning && !manager.rcrunning && !manager.fileopinprogress && !manager.rcSafetyLocked
        var generation: UInt64 = 0
        let session: EagleLaraPosterBoardSession?
        if prepared, support != FileManager.default.temporaryDirectory,
           eagle_rc_lease_snapshot_generation(&generation) {
            session = EagleLaraPosterBoardSession(generation: generation,
                begin: { eagle_rc_lease_begin_operation_if_generation($0) },
                end: { eagle_rc_lease_end_operation() },
                isReady: { lk_access_profile_ready() && lk_access_vfs_isready() })
        } else {
            session = nil
        }
        let store = EagleLaraPosterBoardStore(
            root: support.appendingPathComponent("EagleLaraPosterBoard", isDirectory: true),
            containers: containers, machine: machine, build: build, session: session,
            diagnostic: { EaglePrepareDiagnosticBridge.shared.log($0) }
        )
        return EagleLaraPosterBoardAccess(store: store, machine: machine, build: build,
            version: ProcessInfo.processInfo.operatingSystemVersionString, containers: containers)
    }

    @MainActor var canAttemptAccess: Bool { store.hasCapturedSession }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        EaglePosterBoardDiagnosis(engine: identifier, sourceCommit: sourceCommit, machine: machine,
            version: version, build: build, installationMethod: installationMethod,
            appGroups: [], candidatePaths: [containers.path],
            detail: "prepared sandbox snapshot=\(store.hasCapturedSession); \(store.recoveryDetail)")
    }

    func verifyAccess() throws -> EaglePosterBoardAccessResult { try store.verifyAccess() }

    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        try PosterBoardWriter.installWithPreparedLara(descriptor: descriptor, provider: provider, store: store)
    }

    func restoreDescriptor(at destination: URL) throws { try store.restore(at: destination) }
    var latestInstalledDestination: URL? { store.latestInstalledDestination }
}
