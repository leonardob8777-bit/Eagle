import Darwin
import Foundation

/// Replaces one imported icon theme only after its complete draft is ready.
nonisolated enum EagleIconThemeDirectoryPublisher {
    enum PublishError: LocalizedError {
        case recoveryRequired(backup: URL, original: Error, recovery: Error)

        var errorDescription: String? {
            switch self {
            case let .recoveryRequired(backup, original, recovery):
                return "The new icon theme could not be saved (\(original.localizedDescription)). " +
                    "The previous theme is retained at \(backup.path); recovery failed: \(recovery.localizedDescription)"
            }
        }
    }

    static func publish(staging: URL, to destination: URL, fileManager: FileManager = .default) throws {
        let directory = destination.deletingLastPathComponent().standardizedFileURL
        guard staging.deletingLastPathComponent().standardizedFileURL == directory,
              staging.standardizedFileURL != destination.standardizedFileURL else {
            throw URLError(.badURL)
        }

        let backup = directory.appendingPathComponent(".theme-previous-" + UUID().uuidString, isDirectory: true)
        var movedPrevious = false
        if entryExists(at: destination) {
            try fileManager.moveItem(at: destination, to: backup)
            movedPrevious = true
        }
        do {
            try fileManager.moveItem(at: staging, to: destination)
        } catch {
            if movedPrevious {
                do {
                    try fileManager.moveItem(at: backup, to: destination)
                } catch let recovery {
                    throw PublishError.recoveryRequired(backup: backup, original: error, recovery: recovery)
                }
            }
            throw error
        }
        if movedPrevious { try? fileManager.removeItem(at: backup) }
    }

    private static func entryExists(at url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) } == 0
    }
}
