import Combine
import Foundation

@MainActor
final class EagleCompositionStore: ObservableObject {
    private static let maximumStoredBytes = 64 * 1024 * 1024
    static let shared = EagleCompositionStore(
        applicationSupportDirectory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    )

    @Published private(set) var matches: [EagleSavedComposition]
    private let storageURL: URL
    private let storageError: Error?

    init(applicationSupportDirectory: URL, fileManager: FileManager = .default) {
        let directory = applicationSupportDirectory.appendingPathComponent("EagleMatches", isDirectory: true)
        storageURL = directory.appendingPathComponent("Matches.plist")
        let legacyURL = applicationSupportDirectory
            .appendingPathComponent("LaraMatches", isDirectory: true)
            .appendingPathComponent("Matches.plist")
        let loaded = Self.load(at: storageURL, legacyURL: legacyURL, fileManager: fileManager)
        matches = loaded.matches
        storageError = loaded.error
    }

    private static func load(
        at storageURL: URL, legacyURL: URL, fileManager: FileManager
    ) -> (matches: [EagleSavedComposition], error: Error?) {
        do {
            if let data = try readIfPresent(at: storageURL, fileManager: fileManager) {
                return (try decode(data), nil)
            }
        } catch {
            return ([], error)
        }

        let legacyData: Data
        let legacyMatches: [EagleSavedComposition]
        do {
            guard let data = try readIfPresent(at: legacyURL, fileManager: fileManager) else {
                try fileManager.createDirectory(
                    at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                if let current = try readIfPresent(at: storageURL, fileManager: fileManager) {
                    return (try decode(current), nil)
                }
                return ([], nil)
            }
            legacyData = data
            legacyMatches = try decode(data)
        } catch {
            return ([], error)
        }

        do {
            try importLegacy(legacyData, to: storageURL, fileManager: fileManager)
        } catch {
            let migrationError = error
            // Another instance may have published a current file first. Its
            // contents take priority, including an empty or unreadable file.
            do {
                if let data = try readIfPresent(at: storageURL, fileManager: fileManager) {
                    return (try decode(data), nil)
                }
                return (legacyMatches, migrationError)
            } catch {
                return ([], error)
            }
        }
        do {
            guard try EagleBoundedDownloadedData.read(
                at: storageURL, maximumBytes: Self.maximumStoredBytes
            ) == legacyData else {
                throw CocoaError(.fileWriteUnknown)
            }
            return (legacyMatches, nil)
        } catch {
            return ([], error)
        }
    }

    private static func readIfPresent(at url: URL, fileManager: FileManager) throws -> Data? {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber,
                  size.int64Value <= Self.maximumStoredBytes else {
                throw CocoaError(.fileReadUnknown)
            }
            // The file can change after metadata lookup. Bound the bytes and
            // reject a substituted symlink on the descriptor actually opened.
            return try EagleBoundedDownloadedData.read(
                at: url, maximumBytes: Self.maximumStoredBytes
            )
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            // Data follows links. A dangling link still occupies the destination
            // and must not be treated as permission to import or overwrite it.
            do {
                _ = try fileManager.attributesOfItem(atPath: url.path)
            } catch let metadataError as NSError where metadataError.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(metadataError.code) {
                return nil
            }
            throw error
        }
    }

    private static func decode(_ data: Data) throws -> [EagleSavedComposition] {
        try PropertyListDecoder().decode([EagleSavedComposition].self, from: data)
    }

    private static func importLegacy(
        _ data: Data, to destination: URL, fileManager: FileManager
    ) throws {
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent(".migration-" + UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? fileManager.removeItem(at: staging) }
        let copy = staging.appendingPathComponent("Matches.plist")
        try data.write(to: copy, options: .withoutOverwriting)
        guard try EagleBoundedDownloadedData.read(
            at: copy, maximumBytes: Self.maximumStoredBytes
        ) == data else { throw CocoaError(.fileWriteUnknown) }

        // Publish a complete copy on the same volume without replacing a file
        // created by another instance. This links the staged copy, never legacy.
        try fileManager.linkItem(at: copy, to: destination)
    }

    func save(_ composition: EagleSavedComposition) throws {
        var updated = matches
        updated.insert(composition, at: 0)
        try persist(Array(updated.prefix(8)))
    }

    func delete(_ composition: EagleSavedComposition) throws {
        try persist(matches.filter { $0.id != composition.id })
    }

    private func persist(_ updated: [EagleSavedComposition]) throws {
        if let storageError { throw storageError }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(updated)
        guard data.count <= Self.maximumStoredBytes else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: storageURL, options: .atomic)
        matches = updated
    }
}
