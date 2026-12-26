import Darwin
import CryptoKit
import Foundation

/// Disk-only adapter. The first legacy import may be large, so a caller can
/// prepare it on a detached worker before requesting a synchronous URL.
/// Production uses immutable paths, FileManager.default and the static
/// publisher. Adapter-owned attempt and failure state is protected by taskLock.
/// Injected test managers/publishers must synchronize
/// their own mutable state when exercising prepareInBackground().
nonisolated final class EagleStyleRecoveryStorage: @unchecked Sendable {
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
    private let immediateImportLimit: Int64 = 16 * 1_024 * 1_024
    private let taskLock = NSLock()
    private var backgroundAttempt: (id: UUID, task: Task<Void, Error>)?
    private var backgroundFailure: EagleStyleRecoveryReadError?

    private struct RecordReceipt: Equatable {
        let byteCount: Int
        let digest: [UInt8]

        init(_ data: Data) {
            byteCount = data.count
            digest = Array(SHA256.hash(data: data))
        }

        func matches(_ data: Data) -> Bool {
            data.count == byteCount && Array(SHA256.hash(data: data)) == digest
        }
    }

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
            if hasBackgroundAttempt(), try !directoryExists(directory) {
                throw importInProgressError()
            }
            if let failure = cachedBackgroundFailure(), try !directoryExists(directory) {
                // A damaged or unwritable legacy set must not be retried on
                // every Styles tap. Guardian has an explicit Retry action.
                throw failureWithRetryInstruction(failure)
            }
            if Thread.isMainThread,
               let bytes = try legacyImportFootprint(), bytes > immediateImportLimit {
                if let failure = launchBackgroundPreparation() {
                    throw failureWithRetryInstruction(failure)
                }
                throw importInProgressError()
            }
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

    func prepareInBackground(retry: Bool = false) async throws {
        if try directoryExists(directory) {
            try validateAuthority()
            return
        }
        // The failure check and task creation share one lock. A worker that
        // fails between a caller's earlier checks cannot be silently retried.
        let attempt: (id: UUID, task: Task<Void, Error>)
        do {
            attempt = try backgroundPreparation(retry: retry)
        } catch {
            if resolvedBackgroundFailure(error) == nil { return }
            throw error
        }
        do {
            try await attempt.task.value
            finishBackgroundAttempt(attempt.id, failure: nil)
        } catch {
            let failure = resolvedBackgroundFailure(error)
            finishBackgroundAttempt(attempt.id, failure: failure)
            if let failure { throw failure }
        }
    }

    /// Start only for installations with an unmigrated legacy recovery record.
    /// A new installation remains lazy and does not create storage at launch.
    func prewarmLegacyImportIfPresent() {
        do {
            guard let bytes = try legacyImportFootprint(),
                  bytes <= immediateImportLimit else { return }
        } catch {
            // An invalid legacy path is handled by the normal fail-closed
            // reader when a user requests a recovery action.
            return
        }
        _ = launchBackgroundPreparation()
    }

    private func legacyImportFootprint() throws -> Int64? {
        guard try !directoryExists(directory), try directoryExists(legacyDirectory) else {
            return nil
        }
        var total: Int64 = 0
        var found = false
        for record in Record.allCases {
            let url = legacyDirectory.appendingPathComponent(record.rawValue)
            guard try EagleStyleRecoveryFileReader.hasEntry(at: url, fileManager: fm) else {
                continue
            }
            let attributes = try fm.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let length = attributes[.size] as? NSNumber,
                  length.int64Value >= 0 else { throw CocoaError(.fileReadUnknown) }
            let (next, overflow) = total.addingReportingOverflow(length.int64Value)
            guard !overflow else { throw URLError(.dataLengthExceedsMaximum) }
            total = next
            found = true
        }
        return found ? total : nil
    }

    private func importInProgressError() -> Error {
        NSError(
            domain: "EagleStyleRecovery", code: 3,
            userInfo: [NSLocalizedDescriptionKey: EagleLocalization.text(
                en: "Previous recovery data is being imported. Please retry shortly.",
                es: "Se están importando los datos de recuperación anteriores. Reintenta en un momento."
            )]
        )
    }

    private func failureWithRetryInstruction(
        _ failure: EagleStyleRecoveryReadError
    ) -> EagleStyleRecoveryReadError {
        let instruction = EagleLocalization.text(
            en: "Open Guardian in Eagle System and tap Retry after reviewing your saved recovery files.",
            es: "Abre Guardian en Eagle System y pulsa Reintentar después de revisar los archivos de recuperación guardados."
        )
        return EagleStyleRecoveryReadError(underlying: NSError(
            domain: "EagleStyleRecovery", code: 4,
            userInfo: [
                NSLocalizedDescriptionKey: failure.localizedDescription + " " + instruction,
                NSUnderlyingErrorKey: failure.underlying
            ]
        ))
    }

    @discardableResult
    private func launchBackgroundPreparation() -> EagleStyleRecoveryReadError? {
        let attempt: (id: UUID, task: Task<Void, Error>)
        do {
            attempt = try backgroundPreparation(retry: false)
        } catch let failure as EagleStyleRecoveryReadError {
            return failure
        } catch {
            return EagleStyleRecoveryReadError(underlying: error)
        }
        Task.detached { [self] in
            do {
                try await attempt.task.value
                finishBackgroundAttempt(attempt.id, failure: nil)
            } catch {
                let failure = resolvedBackgroundFailure(error)
                finishBackgroundAttempt(attempt.id, failure: failure)
                if let failure {
                    NSLog("(styles recovery import) %@", failure.localizedDescription)
                }
            }
        }
        return nil
    }

    private func backgroundPreparation(retry: Bool) throws -> (id: UUID, task: Task<Void, Error>) {
        taskLock.lock()
        defer { taskLock.unlock() }
        if let backgroundAttempt { return backgroundAttempt }
        if !retry, let backgroundFailure { throw backgroundFailure }
        backgroundFailure = nil
        let attempt = (id: UUID(), task: Task.detached(priority: .userInitiated) {
            try self.prepare()
        })
        backgroundAttempt = attempt
        return attempt
    }

    private func finishBackgroundAttempt(
        _ id: UUID, failure: EagleStyleRecoveryReadError?
    ) {
        taskLock.lock()
        defer { taskLock.unlock() }
        if backgroundAttempt?.id == id {
            backgroundAttempt = nil
            backgroundFailure = failure
        }
    }

    private func resolvedBackgroundFailure(_ error: Error) -> EagleStyleRecoveryReadError? {
        // A competing synchronous caller may have published the complete
        // directory first. Accept only its valid authority; a corrupt
        // competitor remains a real, cached error.
        do {
            if try directoryExists(directory) {
                try validateAuthority()
                return nil
            }
        } catch {
            return error as? EagleStyleRecoveryReadError ??
                EagleStyleRecoveryReadError(underlying: error)
        }
        return error as? EagleStyleRecoveryReadError ??
            EagleStyleRecoveryReadError(underlying: error)
    }

    private func cachedBackgroundFailure() -> EagleStyleRecoveryReadError? {
        taskLock.lock()
        defer { taskLock.unlock() }
        return backgroundFailure
    }

    private func hasBackgroundAttempt() -> Bool {
        taskLock.lock()
        defer { taskLock.unlock() }
        return backgroundAttempt != nil
    }

    private func prepare() throws {
        if try directoryExists(directory) {
            try validateAuthority()
            return
        }

        // Keep only hashes across the three records. A legitimate recovery
        // plist may approach 1 GiB; retaining all three source Data values,
        // their staged readback, and a second source set can exhaust memory.
        let receipts = try legacyRecordReceipts(validatingPayloads: true)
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
            try Task.checkCancellation()
            guard let receipt = receipts[record] else { continue }
            do {
                guard let source = try EagleStyleRecoveryFileReader.readDataIfPresent(
                    at: legacyDirectory.appendingPathComponent(record.rawValue), fileManager: fm
                ), receipt.matches(source) else { throw CocoaError(.fileReadUnknown) }
                try source.write(to: staging.appendingPathComponent(record.rawValue), options: .withoutOverwriting)
            }
            do {
                guard let staged = try EagleStyleRecoveryFileReader.readDataIfPresent(
                    at: staging.appendingPathComponent(record.rawValue), fileManager: fm
                ), receipt.matches(staged) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        try marker.write(to: staging.appendingPathComponent(markerName), options: .withoutOverwriting)
        guard try EagleStyleRecoveryFileReader.readDataIfPresent(
            at: staging.appendingPathComponent(markerName), fileManager: fm
        ) == marker else { throw CocoaError(.fileWriteUnknown) }
        // Do not publish a mixture if the legacy set changed during copying.
        guard try legacyRecordReceipts(validatingPayloads: false) == receipts else {
            throw CocoaError(.fileReadUnknown)
        }

        // The marker and all payloads become visible together. A competing
        // destination is an error; never overwrite or merge it on this attempt.
        try publication(staging, directory)
        try validateAuthority()
    }

    private func legacyRecordReceipts(validatingPayloads: Bool) throws -> [Record: RecordReceipt] {
        _ = try directoryExists(legacyDirectory)
        var receipts: [Record: RecordReceipt] = [:]
        for record in Record.allCases {
            try Task.checkCancellation()
            guard let data = try EagleStyleRecoveryFileReader.readDataIfPresent(
                at: legacyDirectory.appendingPathComponent(record.rawValue), fileManager: fm
            ) else { continue }
            if validatingPayloads {
                switch record {
                case .lastChange, .pendingChange:
                    _ = try EagleStyleRecoveryFileReader.decode(CompleteStyleUndoSnapshot.self, from: data)
                case .originalPasscode:
                    _ = try EagleStyleRecoveryFileReader.decode([CompleteStyleFileSnapshot].self, from: data)
                }
            }
            receipts[record] = RecordReceipt(data)
        }
        return receipts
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
