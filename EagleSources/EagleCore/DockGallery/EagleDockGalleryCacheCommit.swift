import Foundation

/// Publishes prepared frames while retaining the previous cache until the new
/// directory is in place. The caller owns staging and validates its contents.
@MainActor
enum EagleDockGalleryCacheCommit {
    enum CommitError: Error {
        case recoveryFailed(backup: URL, original: Error, recovery: Error)
    }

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
        var backup: URL?
        do {
            try prepareFrames()
            guard cacheRoot.resolvingSymlinksInPath().path == resolvedRoot,
                  EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
                  EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot) else { throw URLError(.badURL) }
            if fileManager.fileExists(atPath: destination.path) {
                let previous = cacheRoot.appendingPathComponent(
                    ".\(destination.lastPathComponent)-previous-\(UUID().uuidString)", isDirectory: true
                )
                guard EagleDockGalleryCachePath.isDirectChild(previous, of: cacheRoot),
                      !fileManager.fileExists(atPath: previous.path) else { throw URLError(.badURL) }
                try fileManager.moveItem(at: destination, to: previous)
                backup = previous
            }
            do {
                try fileManager.moveItem(at: staging, to: destination)
            } catch {
                if let previous = backup {
                    do {
                        try fileManager.moveItem(at: previous, to: destination)
                    } catch let recovery {
                        throw CommitError.recoveryFailed(backup: previous, original: error, recovery: recovery)
                    }
                    backup = nil
                }
                throw error
            }
            if let backup { try? fileManager.removeItem(at: backup) }
        } catch {
            if cacheRoot.resolvingSymlinksInPath().path == resolvedRoot,
               EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot) {
                try? fileManager.removeItem(at: staging)
            }
            throw error
        }
    }
}
