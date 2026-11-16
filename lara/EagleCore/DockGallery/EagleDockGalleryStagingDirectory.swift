import Foundation

/// Owns temporary package-directory creation outside the Gallery screen.
/// The caller retains its file manager and original cleanup scope.
@MainActor
enum EagleDockGalleryStagingDirectory {
    typealias MakeIdentifier = @MainActor @Sendable () -> UUID

    static func create(
        beside destination: URL,
        themeID: String,
        fileManager: FileManager,
        cacheRoot: URL,
        makeIdentifier: MakeIdentifier = { UUID() }
    ) throws -> URL {
        guard EagleDockGalleryCachePath.isSafeIdentifier(themeID),
              EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot) else {
            throw URLError(.badURL)
        }
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(themeID)-\(makeIdentifier().uuidString)", isDirectory: true)
        guard EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
              staging.standardizedFileURL.path != destination.standardizedFileURL.path else { throw URLError(.badURL) }
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        return staging
    }
}
