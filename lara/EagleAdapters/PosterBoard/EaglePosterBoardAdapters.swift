import Foundation

nonisolated enum EaglePosterBoardAccesses {
    static var selected: any EaglePosterBoardAccess {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 {
            return EagleKamuiPosterBoardAccess()
        }
        return EagleDarkSwordPosterBoardAccess()
    }
}

nonisolated struct EagleDarkSwordPosterBoardAccess: EaglePosterBoardAccess {
    let identifier = "darksword"
    let sourceCommit = "legacy-eagle"
    let maximumDescriptorsPerInstall = 64

    @MainActor var canAttemptAccess: Bool {
        EaglePosterBoardUUID.allowsInstallWithoutPreparing || laramgr.shared.sbxready
    }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: devicemachine(),
            version: ProcessInfo.processInfo.operatingSystemVersionString,
            build: eagleSystemBuild() ?? "unknown", installationMethod: installationMethod,
            appGroups: [], candidatePaths: EaglePosterBoardUUID.saved.map { [$0] } ?? [],
            detail: "Saved UUID is a path hint, not verified access"
        )
    }

    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        let readable = EaglePosterBoardUUID.discoverAndSave() != nil
        guard readable || EaglePosterBoardUUID.allowsInstallWithoutPreparing else {
            throw AnimatedWallpaperError.posterBoardUnavailable
        }
        return EaglePosterBoardAccessResult(
            canRead: readable, canWrite: true, writeProbeVerified: false,
            detail: readable ? "prepared container" : "saved UUID, write only"
        )
    }

    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        try PosterBoardWriter.install(descriptor: descriptor, extensionIdentifier: provider,
                                      preserveDescriptorName: false)
    }

    func restoreDescriptor(at destination: URL) throws {
        guard EaglePosterBoardUUID.discoverAndSave() != nil else {
            throw AnimatedWallpaperError.posterBoardUnavailable
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: destination.path) else { return }
        try fm.removeItem(at: destination)
        guard !fm.fileExists(atPath: destination.path) else {
            throw AnimatedWallpaperError.installationFailed
        }
    }

    var latestInstalledDestination: URL? { nil }
}

nonisolated struct EagleKamuiPosterBoardAccess: EaglePosterBoardAccess {
    let identifier = "kamui"
    let sourceCommit = "4023876e9578e9241363782c30ec665c1839f01d"
    let maximumDescriptorsPerInstall = 1

    @MainActor var canAttemptAccess: Bool { EagleKamuiBridge.hasSignedAppGroupEntitlement() }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        let snapshot = EagleKamuiBridge.diagnosticSnapshot()
        return EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: devicemachine(),
            version: ProcessInfo.processInfo.operatingSystemVersionString,
            build: eagleSystemBuild() ?? "unknown", installationMethod: installationMethod,
            appGroups: snapshot["appGroups"] as? [String] ?? [],
            candidatePaths: snapshot["candidatePaths"] as? [String] ?? [],
            detail: "Entitlements and paths only; sandbox token not requested"
        )
    }

    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        let probe = try EagleKamuiBridge.verifyAccess()
        let counts = probe["descriptorCounts"] as? [String: Int] ?? [:]
        let summary = counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ", ")
        return EaglePosterBoardAccessResult(canRead: true, canWrite: true, writeProbeVerified: true,
                                     detail: "iOS 27 class-7 App Group lease; \(summary)")
    }

    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        let path = try EagleKamuiBridge.installDescriptor(descriptor, provider: provider)
        return PosterBoardInstallResult(destination: URL(fileURLWithPath: path), wasCreated: true)
    }

    func restoreDescriptor(at destination: URL) throws {
        _ = try EagleKamuiBridge.restoreDescriptor(atPath: destination.path)
    }

    var latestInstalledDestination: URL? {
        EagleKamuiBridge.latestInstalledDescriptorPath().map { URL(fileURLWithPath: $0) }
    }
}
