import Foundation

nonisolated enum EaglePosterBoardAccesses {
    static let experimentalPreferenceKey = "eagle.posterBoard.experimentalAdapter"

    @MainActor static var usesLaraRoute: Bool { selected.identifier == "lara" }

    @MainActor static var selected: any EaglePosterBoardAccess {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let context = EagleAccessContext(version: version, machine: devicemachine(), systemBuild: eagleSystemBuild())
        if let route = EagleAccessComposition.select(for: context),
           route.engineID == "lara", route.scope == .fullPrepare,
           EaglePrepareEngineRegistry.make(for: route) != nil {
            return EagleLaraPosterBoardAccess.capture(manager: .shared)
        }
        if EaglePosterBoardExperimentPolicy.usesExperimentalRoute(version) {
            let recorded = EagleKamuiBridge.latestInstalledAdapterIdentifier()
            let choice = recorded ?? UserDefaults.standard.string(forKey: experimentalPreferenceKey)
            if choice == "worse_query" &&
                (recorded != nil || (version.majorVersion == 27 && version.minorVersion == 2)) {
                return EagleWorseQueryPosterBoardAccess()
            }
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
        EaglePosterBoardUUID.allowsInstallWithoutPreparing || EagleAccessManager.shared.sbxready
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

    @MainActor var canAttemptAccess: Bool {
        !EaglePosterBoardExperimentPolicy.mutationPaused && EaglePosterBoardExperimentPolicy.permitsKamuiProbe(
            ProcessInfo.processInfo.operatingSystemVersion
        ) && EagleKamuiBridge.hasUsableAppGroup()
    }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        let snapshot = EagleKamuiBridge.diagnosticSnapshot()
        let receiptStatus = snapshot["receiptStatus"] as? String ?? "unknown"
        let receiptAdapter = snapshot["receiptAdapter"] as? String ?? "unknown"
        let receiptError = snapshot["receiptError"] as? String ?? ""
        let receiptDetail = receiptError.isEmpty ? "" : "; receiptError=\(receiptError)"
        return EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: devicemachine(),
            version: ProcessInfo.processInfo.operatingSystemVersionString,
            build: eagleSystemBuild() ?? "unknown", installationMethod: installationMethod,
            appGroups: snapshot["appGroups"] as? [String] ?? [],
            candidatePaths: snapshot["candidatePaths"] as? [String] ?? [],
            detail: "Entitlements and paths only; sandbox token not requested; receipt=\(receiptStatus); receiptAdapter=\(receiptAdapter)\(receiptDetail)"
        )
    }

    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        let probe = try EagleKamuiBridge.verifyAccess()
        let counts = probe["descriptorCounts"] as? [String: Int] ?? [:]
        let summary = counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ", ")
        return EaglePosterBoardAccessResult(canRead: true,
            canWrite: !EaglePosterBoardExperimentPolicy.mutationPaused,
            writeProbeVerified: true,
            detail: "class-7 App Group lease; \(summary); mutationAllowed=\(!EaglePosterBoardExperimentPolicy.mutationPaused)")
    }

    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        guard !EaglePosterBoardExperimentPolicy.mutationPaused else {
            throw EagleWallpaperError.experimentalRestorePaused
        }
        let path = try EagleKamuiBridge.installDescriptor(descriptor, provider: provider)
        return PosterBoardInstallResult(destination: URL(fileURLWithPath: path), wasCreated: true)
    }

    func restoreDescriptor(at destination: URL) throws {
        guard !EaglePosterBoardExperimentPolicy.mutationPaused else {
            throw EagleWallpaperError.experimentalRestorePaused
        }
        _ = try EagleKamuiBridge.restoreDescriptor(atPath: destination.path)
    }

    var latestInstalledDestination: URL? {
        EagleKamuiBridge.latestInstalledDescriptorPath().map { URL(fileURLWithPath: $0) }
    }
}

/// Explicit iOS 27.2 comparison of worse_query's class-7 query flags. This is
/// the same underlying App Group symlink primitive as Kamui, not an independent
/// fallback. Eagle owns the shared PosterBoard install and recovery logic.
nonisolated struct EagleWorseQueryPosterBoardAccess: EaglePosterBoardAccess {
    let identifier = "worse_query"
    let sourceCommit = "d1540e20cd82b974d891e0551ced6d6aeb570ac2"
    let maximumDescriptorsPerInstall = 1

    @MainActor var canAttemptAccess: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return !EaglePosterBoardExperimentPolicy.mutationPaused &&
            version.majorVersion == 27 && version.minorVersion == 2 &&
            EagleKamuiBridge.hasUsableAppGroup()
    }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        let snapshot = EagleKamuiBridge.diagnosticSnapshot()
        let receiptStatus = snapshot["receiptStatus"] as? String ?? "unknown"
        let receiptAdapter = snapshot["receiptAdapter"] as? String ?? "unknown"
        let receiptError = snapshot["receiptError"] as? String ?? ""
        let receiptDetail = receiptError.isEmpty ? "" : "; receiptError=\(receiptError)"
        return EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: devicemachine(),
            version: ProcessInfo.processInfo.operatingSystemVersionString,
            build: eagleSystemBuild() ?? "unknown", installationMethod: installationMethod,
            appGroups: snapshot["appGroups"] as? [String] ?? [],
            candidatePaths: snapshot["candidatePaths"] as? [String] ?? [],
            detail: "Class-7 flag variant; entitlements and paths only; token not requested; receipt=\(receiptStatus); receiptAdapter=\(receiptAdapter)\(receiptDetail)"
        )
    }

    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        let probe = try EagleKamuiBridge.verifyWorseQueryAccess()
        let counts = probe["descriptorCounts"] as? [String: Int] ?? [:]
        let summary = counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ", ")
        return EaglePosterBoardAccessResult(canRead: true,
            canWrite: !EaglePosterBoardExperimentPolicy.mutationPaused,
            writeProbeVerified: true,
            detail: "worse_query class-7 flag variant; \(summary); mutationAllowed=\(!EaglePosterBoardExperimentPolicy.mutationPaused)")
    }

    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        guard !EaglePosterBoardExperimentPolicy.mutationPaused else {
            throw EagleWallpaperError.experimentalRestorePaused
        }
        let path = try EagleKamuiBridge.installWorseQueryDescriptor(descriptor, provider: provider)
        return PosterBoardInstallResult(destination: URL(fileURLWithPath: path), wasCreated: true)
    }

    func restoreDescriptor(at destination: URL) throws {
        guard !EaglePosterBoardExperimentPolicy.mutationPaused else {
            throw EagleWallpaperError.experimentalRestorePaused
        }
        _ = try EagleKamuiBridge.restoreWorseQueryDescriptor(atPath: destination.path)
    }

    var latestInstalledDestination: URL? {
        EagleKamuiBridge.latestInstalledDescriptorPath().map { URL(fileURLWithPath: $0) }
    }
}
