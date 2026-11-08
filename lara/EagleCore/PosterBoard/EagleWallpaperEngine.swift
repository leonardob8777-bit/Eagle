import Foundation

/// The wallpaper experiment's complete engine boundary. No other Eagle feature uses it.
nonisolated protocol EagleWallpaperEngine {
    var identifier: String { get }
    @MainActor var canAttemptAccess: Bool { get }
    func access() throws -> EagleWallpaperAccess
    func install(descriptor: URL, provider: String) throws -> PosterBoardInstallResult
    func restore(destination: URL) throws
}

nonisolated struct EagleWallpaperAccess {
    let canRead: Bool
    let canWrite: Bool
    let detail: String
}

nonisolated enum EagleWallpaperEngines {
    static var selected: any EagleWallpaperEngine {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 {
            return EagleKamuiWallpaperEngine()
        }
        return EagleDarkSwordWallpaperEngine()
    }
}

nonisolated struct EagleDarkSwordWallpaperEngine: EagleWallpaperEngine {
    let identifier = "darksword"

    @MainActor var canAttemptAccess: Bool {
        EaglePosterBoardUUID.allowsInstallWithoutPreparing || laramgr.shared.sbxready
    }

    func access() throws -> EagleWallpaperAccess {
        let readable = EaglePosterBoardUUID.discoverAndSave() != nil
        guard readable || EaglePosterBoardUUID.allowsInstallWithoutPreparing else {
            throw AnimatedWallpaperError.posterBoardUnavailable
        }
        return EagleWallpaperAccess(canRead: readable, canWrite: true,
                                    detail: readable ? "prepared container" : "saved UUID, write only")
    }

    func install(descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        try PosterBoardWriter.install(descriptor: descriptor, extensionIdentifier: provider,
                                      preserveDescriptorName: false)
    }

    func restore(destination: URL) throws {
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
}

nonisolated struct EagleKamuiWallpaperEngine: EagleWallpaperEngine {
    let identifier = "kamui"

    @MainActor var canAttemptAccess: Bool { EagleKamuiBridge.hasUsableAppGroup() }

    func access() throws -> EagleWallpaperAccess {
        let probe = try EagleKamuiBridge.access()
        let counts = probe["descriptorCounts"] as? [String: Int] ?? [:]
        let summary = counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ", ")
        return EagleWallpaperAccess(canRead: true, canWrite: true,
                                    detail: "iOS 27 class-7 App Group lease; \(summary)")
    }

    func install(descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        let path = try EagleKamuiBridge.installDescriptor(descriptor, provider: provider)
        return PosterBoardInstallResult(destination: URL(fileURLWithPath: path), wasCreated: true)
    }

    func restore(destination: URL) throws {
        _ = try EagleKamuiBridge.restoreDescriptor(atPath: destination.path)
    }

    static var latestInstalledDestination: URL? {
        EagleKamuiBridge.latestInstalledDescriptorPath().map { URL(fileURLWithPath: $0) }
    }
}
