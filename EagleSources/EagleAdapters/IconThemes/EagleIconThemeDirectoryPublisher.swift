import Darwin
import Foundation

/// Replaces one imported icon theme only after its complete draft is ready.
nonisolated enum EagleIconThemeDirectoryPublisher {
    private struct RecoveryManifest: Codable {
        let version: Int
        let destinationName: String
    }

    private static let recoveryPrefix = ".theme-recovery-"
    private static let recoverySuffix = ".json"
    private static let previousPrefix = ".theme-previous-"
    private static let maximumManifestBytes = 4 * 1024

    static func sanitizedName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:")
            .union(.newlines)
            .union(.illegalCharacters)
            .union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != ".", cleaned != "..",
              !cleaned.hasPrefix(".theme-import-"),
              !cleaned.hasPrefix(".theme-previous-"),
              !cleaned.hasPrefix(".theme-recovery-") else { return "Imported Theme" }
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

    /// Called synchronously from the MainActor icon manager. Recovery uses the
    /// same actor, so it cannot observe a live publication between its moves.
    @MainActor
    static func publish(staging: URL, to destination: URL, fileManager: FileManager = .default) throws {
        let directory = destination.deletingLastPathComponent().standardizedFileURL
        let name = destination.lastPathComponent
        guard name != ".", name != "..",
              !name.hasPrefix(".theme-import-"), !name.hasPrefix(previousPrefix),
              !name.hasPrefix(recoveryPrefix),
              staging.lastPathComponent.hasPrefix(".theme-import-"),
              staging.deletingLastPathComponent().standardizedFileURL == directory,
              staging.standardizedFileURL != destination.standardizedFileURL else {
            throw URLError(.badURL)
        }

        let identifier = UUID().uuidString
        let backup = directory.appendingPathComponent(previousPrefix + identifier, isDirectory: true)
        let manifest = directory.appendingPathComponent(recoveryPrefix + identifier + recoverySuffix)
        var movedPrevious = false
        if entryExists(at: destination) {
            guard isDirectoryWithoutSymlink(at: destination) else { throw URLError(.badURL) }
            // Publish the exact destination name before moving its contents.
            // A crash after the move can then be reconciled on the next refresh.
            let record = try JSONEncoder().encode(RecoveryManifest(version: 1, destinationName: name))
            guard record.count <= maximumManifestBytes else { throw URLError(.dataLengthExceedsMaximum) }
            try record.write(to: manifest, options: .atomic)
            guard readManifest(at: manifest)?.destinationName == name else {
                throw CocoaError(.fileWriteUnknown)
            }
            do {
                try fileManager.moveItem(at: destination, to: backup)
            } catch {
                if !entryExists(at: backup) { try? fileManager.removeItem(at: manifest) }
                throw error
            }
            guard entryExists(at: backup), !entryExists(at: destination) else {
                if !entryExists(at: backup) { try? fileManager.removeItem(at: manifest) }
                throw CocoaError(.fileWriteUnknown)
            }
            movedPrevious = true
        }
        do {
            try fileManager.moveItem(at: staging, to: destination)
            guard entryExists(at: destination), !entryExists(at: staging) else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            if movedPrevious {
                do {
                    try fileManager.moveItem(at: backup, to: destination)
                    guard entryExists(at: destination), !entryExists(at: backup) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try? fileManager.removeItem(at: manifest)
                } catch let recovery {
                    throw PublishError.recoveryRequired(backup: backup, original: error, recovery: recovery)
                }
            }
            throw error
        }
        if movedPrevious {
            // If cleanup fails, keep the matching manifest and old theme for
            // diagnosis. Recovery never overwrites the new destination.
            if (try? fileManager.removeItem(at: backup)) != nil && !entryExists(at: backup) {
                try? fileManager.removeItem(at: manifest)
            }
        }
    }

    /// Returns destination names still awaiting recovery. Call before catalog
    /// reconciliation so a temporary read/write failure does not erase a saved
    /// theme selection. Unrecognized files and existing destinations are left
    /// untouched.
    @MainActor
    static func recoverInterrupted(
        in directory: URL, fileManager: FileManager = .default
    ) -> Set<String> {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        var pending: Set<String> = []
        for manifest in contents {
            let filename = manifest.lastPathComponent
            guard filename.hasPrefix(recoveryPrefix), filename.hasSuffix(recoverySuffix) else { continue }
            let identifier = String(filename.dropFirst(recoveryPrefix.count).dropLast(recoverySuffix.count))
            guard UUID(uuidString: identifier) != nil,
                  let record = readManifest(at: manifest), record.version == 1,
                  isSafeDestinationName(record.destinationName) else { continue }
            let backup = directory.appendingPathComponent(previousPrefix + identifier, isDirectory: true)
            guard isDirectoryWithoutSymlink(at: backup) else { continue }
            let destination = directory.appendingPathComponent(record.destinationName, isDirectory: true)
            guard !entryExists(at: destination) else { continue }
            do {
                try fileManager.moveItem(at: backup, to: destination)
                guard entryExists(at: destination), !entryExists(at: backup) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try? fileManager.removeItem(at: manifest)
            } catch {
                pending.insert(record.destinationName)
            }
        }
        return pending
    }

    private static func isSafeDestinationName(_ name: String) -> Bool {
        name == sanitizedName(name) && name != "." && name != ".." &&
            !name.hasPrefix(".theme-import-") && !name.hasPrefix(previousPrefix) &&
            !name.hasPrefix(recoveryPrefix)
    }

    private static func readManifest(at url: URL) -> RecoveryManifest? {
        guard let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ]), values.isRegularFile == true, values.isSymbolicLink != true,
            let size = values.fileSize, size > 0, size <= maximumManifestBytes,
            let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumManifestBytes + 1),
              data.count == size else { return nil }
        return try? JSONDecoder().decode(RecoveryManifest.self, from: data)
    }

    private static func isDirectoryWithoutSymlink(at url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey
        ]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private static func entryExists(at url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) } == 0
    }
}
