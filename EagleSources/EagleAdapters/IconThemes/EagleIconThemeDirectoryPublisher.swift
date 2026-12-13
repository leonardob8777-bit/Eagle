import Darwin
import Foundation

/// Replaces one imported icon theme only after its complete draft is ready.
nonisolated enum EagleIconThemeDirectoryPublisher {
    static func sanitizedName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:")
            .union(.newlines)
            .union(.illegalCharacters)
            .union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != ".", cleaned != "..",
              !cleaned.hasPrefix(".theme-import-"),
              !cleaned.hasPrefix(".theme-previous-") else { return "Imported Theme" }
        return cleaned
    }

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
        let name = destination.lastPathComponent
        guard name != ".", name != "..",
              !name.hasPrefix(".theme-import-"), !name.hasPrefix(".theme-previous-"),
              staging.lastPathComponent.hasPrefix(".theme-import-"),
              staging.deletingLastPathComponent().standardizedFileURL == directory,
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
