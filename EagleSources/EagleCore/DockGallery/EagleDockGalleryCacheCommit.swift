import Foundation

/// Owns the original package preparation/replacement cleanup scope.
/// The caller creates staging first and supplies synchronous frame preparation.
@MainActor
enum EagleDockGalleryCacheCommit {
    static func commit(
        staging: URL,
        to destination: URL,
        fileManager: FileManager,
        cacheRoot: URL,
        prepareFrames: @MainActor () throws -> Void
    ) throws {
        let resolvedRoot = cacheRoot.resolvingSymlinksInPath().path
        guard EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
              EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot),
              staging.standardizedFileURL.path != destination.standardizedFileURL.path else { throw URLError(.badURL) }
        do {
            try prepareFrames()
            guard cacheRoot.resolvingSymlinksInPath().path == resolvedRoot,
                  EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
                  EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot) else { throw URLError(.badURL) }
            if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
            try fileManager.moveItem(at: staging, to: destination)
        } catch {
            if cacheRoot.resolvingSymlinksInPath().path == resolvedRoot,
               EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot) {
                try? fileManager.removeItem(at: staging)
            }
            throw error
        }
    }
}
