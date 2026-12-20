import Foundation

/// Keep the existing DarkSword wallpaper path on iOS 26.0. Newer iOS 26
/// releases can only enter the separate, receipt-based PosterBoard experiment.
/// This is a gallery route, not an Eagle Prepare capability declaration.
nonisolated enum EaglePosterBoardExperimentPolicy {
    // A host race fixture reproduced deletion of another descriptor during
    // selective Restore. Keep mutation unavailable until a restore with
    // descriptor ownership and crash recovery is validated on device.
    static let mutationPaused = true

    static func mutationPaused(for identifier: String) -> Bool {
        mutationPaused && (identifier == "kamui" || identifier == "worse_query")
    }

    static func usesExperimentalRoute(_ version: OperatingSystemVersion) -> Bool {
        (version.majorVersion == 26 && version.minorVersion >= 1) ||
            version.majorVersion == 27
    }

    static func permitsKamuiProbe(_ version: OperatingSystemVersion) -> Bool {
        if version.majorVersion == 26 { return version.minorVersion >= 1 }
        return version.majorVersion == 27 &&
            ((version.minorVersion == 0 && version.patchVersion >= 1) ||
             version.minorVersion == 1 || version.minorVersion == 2)
    }
}

nonisolated struct PosterBoardInstallResult: Sendable {
    let destination: URL
    let wasCreated: Bool
}

/// Eagle's PosterBoard boundary. The .tendies parser and gallery never need to
/// know how a sandbox extension, prepared sandbox, or future transport works.
nonisolated protocol EaglePosterBoardAccess: Sendable {
    var identifier: String { get }
    var sourceCommit: String { get }
    var maximumDescriptorsPerInstall: Int { get }
    @MainActor var canAttemptAccess: Bool { get }
    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis
    func verifyAccess() throws -> EaglePosterBoardAccessResult
    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult
    func restoreDescriptor(at destination: URL) throws
    var latestInstalledDestination: URL? { get }
}

nonisolated struct EaglePosterBoardAccessResult: Sendable {
    let canRead: Bool
    let canWrite: Bool
    let writeProbeVerified: Bool
    let detail: String
}

/// A snapshot is read-only. Candidate paths and entitlements are observations,
/// never proof that PosterBoard can be opened or modified.
nonisolated struct EaglePosterBoardDiagnosis: Sendable {
    let engine: String
    let sourceCommit: String
    let machine: String
    let version: String
    let build: String
    let installationMethod: String
    let appGroups: [String]
    let candidatePaths: [String]
    let detail: String

    var report: String {
        "engine=\(engine) source=\(sourceCommit) machine=\(machine) iOS=\(version) " +
        "build=\(build) install=\(installationMethod) " +
        "appGroups=\(appGroups.isEmpty ? "(none)" : appGroups.joined(separator: ",")) " +
        "candidatePaths=\(candidatePaths.count) firstCandidate=\(candidatePaths.first ?? "(none)") " +
        "access=NOT_TESTED detail=\(detail)"
    }
}
