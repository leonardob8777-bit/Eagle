import Darwin
import Foundation

@MainActor
final class EagleStyleRecoveryStorage {
    nonisolated enum Record: String, CaseIterable {
        case lastChange = "LastChange.plist"
        case pendingChange = "PendingChange.plist"
        case originalPasscode = "OriginalPasscode.plist"
    }

    static let shared = EagleStyleRecoveryStorage(
        applicationSupportDirectory: FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
    )

    private let applicationSupportDirectory: URL
    private let directory: URL
    private let legacyDirectory: URL
    private let fm: FileManager
    private let publication: (URL, URL) throws -> Void
    private let markerName = "StorageVersion"
    private let marker = Data("EagleStyleRecoveryStorage/1\n".utf8)

    init(
        applicationSupportDirectory: URL,
        fileManager: FileManager = .default,
        publication: ((URL, URL) throws -> Void)? = nil
    ) {
        self.applicationSupportDirectory = applicationSupportDirectory
        directory = applicationSupportDirectory.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
        legacyDirectory = applicationSupportDirectory.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        fm = fileManager
        self.publication = publication ?? { try Self.publishExclusively($0, to: $1) }
    }

    // Availability stays lightweight: never decode or import recovery payloads.
    func hasLastChange() throws -> Bool {
        do {
            let source: URL
            if try directoryExists(directory) {
                try validateAuthority()
                source = directory
            } else {
                source = legacyDirectory
            }
            return try EagleStyleRecoveryFileReader.hasEntry(
                at: source.appendingPathComponent(Record.lastChange.rawValue), fileManager: fm
            )
        } catch let error as EagleStyleRecoveryReadError {
            throw error
        } catch {
            throw EagleStyleRecoveryReadError(underlying: error)
        }
    }

    func url(for record: Record) throws -> URL {
        do {
            try prepare()
            return directory.appendingPathComponent(record.rawValue)
        } catch let error as EagleStyleRecoveryReadError {
            throw error
        } catch {
            // Restore must stop before native effects for migration failures,
            // just as it does for an unreadable existing recovery record.
            throw EagleStyleRecoveryReadError(underlying: error)
        }
    }

    private func prepare() throws {
        if try directoryExists(directory) {
            try validateAuthority()
            return
        }

        let records = try legacyRecords()
        if try !directoryExists(applicationSupportDirectory) {
            try fm.createDirectory(at: applicationSupportDirectory, withIntermediateDirectories: true)
        }
        guard try directoryExists(applicationSupportDirectory) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let staging = applicationSupportDirectory.appendingPathComponent(
            ".EagleCompleteStyles-import-" + UUID().uuidString, isDirectory: true
        )
        try fm.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? fm.removeItem(at: staging) }

        for record in Record.allCases {
            if let data = records[record] {
                try data.write(to: staging.appendingPathComponent(record.rawValue), options: .withoutOverwriting)
            }
        }
        try marker.write(to: staging.appendingPathComponent(markerName), options: .withoutOverwriting)
        for record in Record.allCases {
            let data = try EagleStyleRecoveryFileReader.readDataIfPresent(
                at: staging.appendingPathComponent(record.rawValue), fileManager: fm
            )
            guard data == records[record] else { throw CocoaError(.fileWriteUnknown) }
        }
        guard try EagleStyleRecoveryFileReader.readDataIfPresent(
            at: staging.appendingPathComponent(markerName), fileManager: fm
        ) == marker else { throw CocoaError(.fileWriteUnknown) }
        // Do not publish a mixture if the legacy set changed during copying.
        guard try legacyRecords() == records else { throw CocoaError(.fileReadUnknown) }

        // The marker and all payloads become visible together. A competing
        // destination is an error; never overwrite or merge it on this attempt.
        try publication(staging, directory)
        try validateAuthority()
    }

    private func legacyRecords() throws -> [Record: Data] {
        _ = try directoryExists(legacyDirectory)
        var records: [Record: Data] = [:]
        for record in Record.allCases {
            guard let data = try EagleStyleRecoveryFileReader.readDataIfPresent(
                at: legacyDirectory.appendingPathComponent(record.rawValue), fileManager: fm
            ) else { continue }
            switch record {
            case .lastChange, .pendingChange:
                _ = try EagleStyleRecoveryFileReader.decode(CompleteStyleUndoSnapshot.self, from: data)
            case .originalPasscode:
                _ = try EagleStyleRecoveryFileReader.decode([CompleteStyleFileSnapshot].self, from: data)
            }
            records[record] = data
        }
        return records
    }

    private func validateAuthority() throws {
        guard try directoryExists(directory) else { throw CocoaError(.fileReadCorruptFile) }
        let markerURL = directory.appendingPathComponent(markerName)
        let attributes = try fm.attributesOfItem(atPath: markerURL.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.intValue == marker.count,
              try EagleStyleRecoveryFileReader.readDataIfPresent(at: markerURL, fileManager: fm) == marker else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func directoryExists(_ url: URL) throws -> Bool {
        guard try EagleStyleRecoveryFileReader.hasEntry(at: url, fileManager: fm) else { return false }
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileReadUnknown)
        }
        return true
    }

    nonisolated static func publishExclusively(_ source: URL, to destination: URL) throws {
        let result = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
