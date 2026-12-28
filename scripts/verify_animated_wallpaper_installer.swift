import Combine
import Foundation

@MainActor struct EagleWallpaperGalleryAccess {
    let isPrepared: () -> Bool
    let refreshCollections: () -> Bool
    let openPicker: () -> Bool
    let record: (String) -> Void
}
@MainActor enum EaglePosterBoardUUID {
    static var allowsInstallWithoutPreparing = false
}
nonisolated enum AnimatedWallpaperError: LocalizedError {
    case cancelled, posterBoardUnavailable
    var errorDescription: String? { "cancelled" }
}
nonisolated struct EaglePosterBoardAccessResult: Sendable {
    let canRead: Bool, canWrite: Bool, writeProbeVerified: Bool
}
nonisolated protocol EaglePosterBoardAccess: Sendable {
    var identifier: String { get }
    @MainActor var canAttemptAccess: Bool { get }
    func verifyAccess() throws -> EaglePosterBoardAccessResult
    func installDescriptor(_ descriptor: URL, provider: String) throws -> Bool
}
nonisolated struct FixtureLaraPosterAccess: EaglePosterBoardAccess {
    let identifier: String
    let canAttemptAccess: Bool
    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        EaglePosterBoardAccessResult(canRead: true, canWrite: true, writeProbeVerified: true)
    }
    func installDescriptor(_ descriptor: URL, provider: String) throws -> Bool {
        precondition(identifier == "lara" && provider == PosterBoardWriter.collectionsExtension)
        FixtureWrites.shared.append(descriptor)
        return true
    }
}
@MainActor enum EaglePosterBoardAccesses {
    static var identifier = "darksword"
    static var available = true
    static var selected: any EaglePosterBoardAccess {
        FixtureLaraPosterAccess(identifier: identifier, canAttemptAccess: available)
    }
}
actor BuildGate {
    static let shared = BuildGate()
    private(set) var entered = false
    private var released = false
    func wait() async {
        entered = true
        while !released { await Task.yield() }
    }
    func release() { released = true }
    func reset() { entered = false; released = false }
}
nonisolated struct EagleWallpaperMovie: Sendable {
    let url: URL
}
nonisolated enum AnimatedWallpaperBuilder {
    struct BuildResult: Sendable {
        let workingRoot: URL
        let descriptorURL: URL
        @discardableResult func cleanup() -> Bool {
            (try? FileManager.default.removeItem(at: workingRoot)) != nil
        }
    }
    static func recommendedPixelSize() -> CGSize { CGSize(width: 400, height: 800) }
    static func build(
        video: URL,
        autoReverses: Bool,
        targetSize: CGSize,
        isCancelled: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> BuildResult {
        precondition(video.lastPathComponent == "fixture.mov" && autoReverses)
        precondition(targetSize.width == 400 && targetSize.height == 800)
        progress(0.5, "half")
        await BuildGate.shared.wait()
        if isCancelled() { throw AnimatedWallpaperError.cancelled }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return BuildResult(workingRoot: root, descriptorURL: root.appendingPathComponent("descriptor"))
    }
}
nonisolated final class FixtureWrites: @unchecked Sendable {
    static let shared = FixtureWrites()
    private let lock = NSLock()
    private var destinations: [URL] = []
    func append(_ destination: URL) { lock.withLock { destinations.append(destination) } }
    func snapshot() -> [URL] { lock.withLock { destinations } }
}
nonisolated enum PosterBoardWriter {
    static let collectionsExtension = "com.apple.WallpaperKit.CollectionsPoster"
    static func install(descriptor: URL) throws -> Bool {
        FixtureWrites.shared.append(descriptor)
        return true
    }
}

@main struct Checks {
    @MainActor static func main() async {
        let movie = EagleWallpaperMovie(url: URL(fileURLWithPath: "/fixture.mov"))
        var prepared = false
        var events: [String] = []
        let access = EagleWallpaperGalleryAccess(
            isPrepared: { prepared },
            refreshCollections: { events.append("refresh"); return true },
            openPicker: { events.append("picker"); return true },
            record: { events.append($0) }
        )
        let installer = EagleAnimatedWallpaperInstaller(access: access)
        installer.install(movie: movie, autoReverses: true)
        precondition(!installer.isWorking && !installer.didInstall)
        precondition(FixtureWrites.shared.snapshot().isEmpty)

        prepared = true
        installer.install(movie: movie, autoReverses: true)
        precondition(installer.isWorking)
        while !(await BuildGate.shared.entered) { await Task.yield() }
        installer.install(movie: movie, autoReverses: true)
        installer.cancel()
        await BuildGate.shared.release()
        while installer.isWorking { await Task.yield() }
        precondition(!installer.didInstall && installer.resultMessage == "cancelled")
        precondition(FixtureWrites.shared.snapshot().isEmpty && events.isEmpty)

        await BuildGate.shared.reset()
        installer.install(movie: movie, autoReverses: true)
        precondition(installer.isWorking && installer.resultMessage == nil)
        await BuildGate.shared.release()
        // The first install has committed, but its picker and cleanup are
        // still pending. Starting again in this interval used to be allowed.
        while !events.contains("refresh") { await Task.yield() }
        precondition(installer.isWorking && FixtureWrites.shared.snapshot().count == 1)
        installer.install(movie: movie, autoReverses: true)
        precondition(installer.isWorking && FixtureWrites.shared.snapshot().count == 1)
        while !events.contains("picker") { await Task.yield() }
        while installer.isWorking { await Task.yield() }
        let writes = FixtureWrites.shared.snapshot()
        precondition(writes.count == 1 && installer.didInstall && installer.progress == 1)
        precondition(events.first == "refresh")
        while FileManager.default.fileExists(atPath: writes[0].deletingLastPathComponent().path) {
            await Task.yield()
        }

        await BuildGate.shared.reset()
        prepared = false
        EaglePosterBoardUUID.allowsInstallWithoutPreparing = true
        events = []
        installer.install(movie: movie, autoReverses: true)
        precondition(installer.isWorking)
        await BuildGate.shared.release()
        while !events.contains("picker") { await Task.yield() }
        precondition(installer.didInstall && !events.contains("refresh"))
        let allWrites = FixtureWrites.shared.snapshot()
        precondition(allWrites.count == 2)
        while FileManager.default.fileExists(atPath: allWrites[1].deletingLastPathComponent().path) {
            await Task.yield()
        }
        while installer.isWorking { await Task.yield() }
        await BuildGate.shared.reset()
        prepared = true
        EaglePosterBoardAccesses.identifier = "lara"
        EaglePosterBoardAccesses.available = false
        installer.install(movie: movie, autoReverses: true)
        precondition(!installer.isWorking, "Unprepared Lara provider entered the builder")
        EaglePosterBoardAccesses.available = true
        events = []
        installer.install(movie: movie, autoReverses: true)
        await BuildGate.shared.release()
        while installer.isWorking { await Task.yield() }
        precondition(installer.didInstall && !events.contains("refresh") && events.contains("picker"))
        precondition(FixtureWrites.shared.snapshot().count == 3, "Lara creator did not use the selected provider")
        print("PASS: creator legacy flow, Lara provider capture, native proof, picker and cleanup")
    }
}
