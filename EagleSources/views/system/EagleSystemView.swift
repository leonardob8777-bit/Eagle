import CryptoKit
import Combine
import Darwin
import Foundation
import SwiftUI

// MARK: - Guardian

nonisolated enum EagleGuardianError: LocalizedError, Sendable {
    case unreadable
    case unsupported
    case integrity
    case unsafeSnapshot

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return EagleLocalization.text(
                en: "This recovery point could not be read.",
                es: "No se pudo leer este punto de recuperación."
            )
        case .unsupported:
            return EagleLocalization.text(
                en: "This recovery point was created by an unsupported Eagle format.",
                es: "Este punto fue creado con un formato de Eagle no compatible."
            )
        case .integrity:
            return EagleLocalization.text(
                en: "Verification failed. Eagle blocked the restore before changing any file.",
                es: "La verificación falló. Eagle bloqueó la restauración antes de cambiar archivos."
            )
        case .unsafeSnapshot:
            return EagleLocalization.text(
                en: "The recovery point contains an unsafe or incomplete file record.",
                es: "El punto contiene un registro de archivo inseguro o incompleto."
            )
        }
    }
}

nonisolated struct EagleGuardianManifestEntry: Codable, Hashable, Identifiable, Sendable {
    let path: String
    let byteCount: Int
    let digest: String

    var id: String { path }
}

nonisolated struct EagleGuardianCheckpoint: Codable, Identifiable, Sendable {
    let formatVersion: Int
    let id: UUID
    let createdAt: Date
    let title: String
    let components: [String]
    let snapshotPayload: Data
    let snapshotDigest: String
    let manifest: [EagleGuardianManifestEntry]

    var verifiedByteCount: Int {
        manifest.reduce(0) { $0 + $1.byteCount }
    }

    var componentTitles: String {
        let values = components.compactMap { raw in
            CompleteStyleComponent(rawValue: raw)?.title
        }
        return values.isEmpty
            ? EagleLocalization.text(en: "System state", es: "Estado del sistema")
            : values.joined(separator: " · ")
    }

    func verifiedSnapshot() throws -> CompleteStyleUndoSnapshot {
        guard formatVersion == 1 else { throw EagleGuardianError.unsupported }
        guard EagleIntegrity.digest(snapshotPayload) == snapshotDigest,
              let snapshot = try? PropertyListDecoder().decode(
                CompleteStyleUndoSnapshot.self,
                from: snapshotPayload
              ) else {
            throw EagleGuardianError.integrity
        }

        let files = snapshot.passcodeFiles +
            [snapshot.cardFile].compactMap { $0 } +
            (snapshot.wallpaperFilesToRestore ?? [])
        guard files.count <= 576,
              Set(files.map(\.path)).count == files.count,
              files.allSatisfy({
                  $0.path.hasPrefix("/") &&
                  !$0.path.contains("../") &&
                  !$0.data.isEmpty &&
                  $0.data.count <= 64 * 1024 * 1024
              }) else {
            throw EagleGuardianError.unsafeSnapshot
        }

        let wallpaperRoots = (snapshot.wallpaperDirectoriesToRestore ?? []).map {
            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path
        }
        let wallpaperFiles = snapshot.wallpaperFilesToRestore ?? []
        guard wallpaperRoots.allSatisfy({
            $0.contains("/Library/Application Support/PRBPosterExtensionDataStore/") &&
            $0.contains("/Extensions/") &&
            $0.contains("/descriptors/")
        }), wallpaperFiles.allSatisfy({ file in
            wallpaperRoots.contains(where: { file.path.hasPrefix($0 + "/") })
        }) else {
            throw EagleGuardianError.unsafeSnapshot
        }

        let rebuilt = files.map {
            EagleGuardianManifestEntry(
                path: $0.path,
                byteCount: $0.data.count,
                digest: EagleIntegrity.digest($0.data)
            )
        }.sorted { $0.path < $1.path }

        guard rebuilt == manifest.sorted(by: { $0.path < $1.path }) else {
            throw EagleGuardianError.integrity
        }
        return snapshot
    }
}

/// Timeline metadata never retains a checkpoint's image and wallpaper bytes.
nonisolated struct EagleGuardianCheckpointReference: Identifiable, Sendable {
    let id: String
    let url: URL
    let identity: EagleOwnedFileIdentity
    let title: String
    let createdAt: Date
    let components: [String]
    let manifestCount: Int?
    let verifiedByteCount: Int64?
    let fileByteCount: Int64
    let fileModifiedSeconds: Int64
    let fileModifiedNanoseconds: Int64
    let fileChangedSeconds: Int64
    let fileChangedNanoseconds: Int64
    let verifiedAtRefresh: Bool

    var componentTitles: String {
        let values = components.compactMap { CompleteStyleComponent(rawValue: $0)?.title }
        return values.isEmpty
            ? EagleLocalization.text(en: "System state", es: "Estado del sistema")
            : values.joined(separator: " · ")
    }

    var fileStamp: EagleGuardianFileStamp {
        .init(identity: identity, byteCount: fileByteCount,
              modifiedSeconds: fileModifiedSeconds,
              modifiedNanoseconds: fileModifiedNanoseconds,
              changedSeconds: fileChangedSeconds,
              changedNanoseconds: fileChangedNanoseconds)
    }
}

nonisolated struct EagleGuardianFileStamp: Sendable, Equatable {
    let identity: EagleOwnedFileIdentity
    let byteCount: Int64
    let modifiedSeconds: Int64
    let modifiedNanoseconds: Int64
    let changedSeconds: Int64
    let changedNanoseconds: Int64

    init?(info: stat) {
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1, info.st_size > 0 else { return nil }
        self.init(identity: EagleOwnedFileIdentity(info), byteCount: info.st_size,
                  modifiedSeconds: Int64(info.st_mtimespec.tv_sec),
                  modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
                  changedSeconds: Int64(info.st_ctimespec.tv_sec),
                  changedNanoseconds: Int64(info.st_ctimespec.tv_nsec))
    }

    init(identity: EagleOwnedFileIdentity, byteCount: Int64,
         modifiedSeconds: Int64, modifiedNanoseconds: Int64,
         changedSeconds: Int64, changedNanoseconds: Int64) {
        self.identity = identity
        self.byteCount = byteCount
        self.modifiedSeconds = modifiedSeconds
        self.modifiedNanoseconds = modifiedNanoseconds
        self.changedSeconds = changedSeconds
        self.changedNanoseconds = changedNanoseconds
    }
}

nonisolated struct EagleGuardianPendingReference: Sendable {
    let url: URL
    let fileStamp: EagleGuardianFileStamp
}

nonisolated struct EagleGuardianDiscardPreflight: Sendable {
    let directoryIdentity: EagleOwnedFileIdentity
    let lastChangeStamp: EagleGuardianFileStamp?
    let originalPasscodeStamp: EagleGuardianFileStamp?
}

nonisolated enum EagleGuardianPendingStatus: Sendable {
    case checking
    case absent
    case present(EagleGuardianPendingReference)
    case failure(String)

    var errorMessage: String? {
        if case .failure(let message) = self { return message }
        return nil
    }
}

nonisolated enum EagleGuardianRestoreSource: Sendable {
    case archive(EagleGuardianCheckpointReference)
    case pending(EagleGuardianPendingReference)

    var id: String {
        switch self {
        case .archive(let reference): return reference.id
        case .pending(let reference): return reference.url.path
        }
    }
}

nonisolated struct EagleGuardianVerifiedRestore: Sendable {
    let snapshot: CompleteStyleUndoSnapshot
    let title: String
}

nonisolated enum EagleIntegrity {
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// File verification is shared by the timeline and the background restore worker.
/// It always reads a pinned regular-file descriptor and never maps mutable bytes.
nonisolated enum EagleGuardianRecoveryCodec {
    static let maximumEncodedCheckpointBytes = 196 * 1024 * 1024
    static let maximumEagerPendingBytes = 8 * 1024 * 1024
    static let maximumInlineCopyBytes = 8 * 1024 * 1024
    // Existing Undo storage accepts XML and binary Pending records up to 1 GiB.
    // The decoded snapshot must still re-encode within Guardian's 192 MiB cap.
    static let maximumPendingBytes = 1_024 * 1_024 * 1_024

    static var archiveDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Eagle", isDirectory: true)
            .appendingPathComponent("Guardian", isDirectory: true)
    }

    static var pendingURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EagleCompleteStyles", isDirectory: true)
            .appendingPathComponent("PendingChange.plist")
    }

    static func matchesSource(_ source: EagleGuardianRestoreSource) -> Bool {
        switch source {
        case .archive(let reference):
            return reference.url.deletingLastPathComponent().standardizedFileURL ==
                archiveDirectory.standardizedFileURL &&
                reference.url.pathExtension == "guardian" &&
                UUID(uuidString: reference.url.deletingPathExtension().lastPathComponent) != nil &&
                matchesFile(at: reference.url, stamp: reference.fileStamp)
        case .pending(let reference):
            return reference.url.standardizedFileURL == pendingURL.standardizedFileURL &&
                matchesFile(at: reference.url, stamp: reference.fileStamp)
        }
    }

    static func matchesFile(at url: URL, stamp: EagleGuardianFileStamp) -> Bool {
        var info = stat()
        return Darwin.lstat(url.path, &info) == 0 &&
            EagleGuardianFileStamp(info: info) == stamp
    }

    static func validateDiscardCompanions() throws -> EagleGuardianDiscardPreflight {
        let parent = pendingURL.deletingLastPathComponent()
        var directory = stat()
        guard Darwin.lstat(parent.path, &directory) == 0,
              directory.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw EagleGuardianError.unreadable
        }
        let preflight = EagleGuardianDiscardPreflight(
            directoryIdentity: EagleOwnedFileIdentity(directory),
            lastChangeStamp: try validatedCompanionStamp(
                CompleteStyleUndoSnapshot.self,
                at: parent.appendingPathComponent("LastChange.plist")
            ),
            originalPasscodeStamp: try validatedCompanionStamp(
                [CompleteStyleFileSnapshot].self,
                at: parent.appendingPathComponent("OriginalPasscode.plist")
            )
        )
        guard matchesDiscardCompanions(preflight) else { throw EagleGuardianError.unreadable }
        return preflight
    }

    static func matchesDiscardCompanions(_ preflight: EagleGuardianDiscardPreflight) -> Bool {
        let parent = pendingURL.deletingLastPathComponent()
        var directory = stat()
        guard Darwin.lstat(parent.path, &directory) == 0,
              directory.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              EagleOwnedFileIdentity(directory) == preflight.directoryIdentity else { return false }
        return matchesOptionalCompanion(at: parent.appendingPathComponent("LastChange.plist"),
                                        stamp: preflight.lastChangeStamp) &&
            matchesOptionalCompanion(at: parent.appendingPathComponent("OriginalPasscode.plist"),
                                     stamp: preflight.originalPasscodeStamp)
    }

    private static func validatedCompanionStamp<Value: Decodable>(
        _ type: Value.Type, at url: URL
    ) throws -> EagleGuardianFileStamp? {
        guard let (data, stamp) = try readFileWithStamp(
            at: url, expected: nil, maximumBytes: maximumPendingBytes,
            allowAbsent: true
        ) else { return nil }
        try Task.checkCancellation()
        guard (try? PropertyListDecoder().decode(type, from: data)) != nil,
              matchesFile(at: url, stamp: stamp) else { throw EagleGuardianError.unreadable }
        return stamp
    }

    private static func matchesOptionalCompanion(
        at url: URL, stamp: EagleGuardianFileStamp?
    ) -> Bool {
        if let stamp { return matchesFile(at: url, stamp: stamp) }
        var info = stat()
        return Darwin.lstat(url.path, &info) != 0 && errno == ENOENT
    }

    static func readArchive(
        at url: URL, expected: EagleGuardianFileStamp? = nil
    ) throws -> (checkpoint: EagleGuardianCheckpoint, snapshot: CompleteStyleUndoSnapshot) {
        guard let data = try readFile(at: url, expected: expected,
                                      maximumBytes: maximumEncodedCheckpointBytes) else {
            throw EagleGuardianError.unreadable
        }
        try Task.checkCancellation()
        guard url.pathExtension == "guardian",
              let namedID = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
              let checkpoint = try? PropertyListDecoder().decode(
                EagleGuardianCheckpoint.self, from: data
              ), checkpoint.id == namedID else { throw EagleGuardianError.unreadable }
        let snapshot = try checkpoint.verifiedSnapshot()
        try Task.checkCancellation()
        return (checkpoint, snapshot)
    }

    static func readPending(
        at url: URL, expected: EagleGuardianFileStamp? = nil
    ) throws -> (reference: EagleGuardianPendingReference,
                 restore: EagleGuardianVerifiedRestore)? {
        guard url.standardizedFileURL == pendingURL.standardizedFileURL else {
            throw EagleGuardianError.unreadable
        }
        guard let (data, stamp) = try readFileWithStamp(
            at: url, expected: expected, maximumBytes: maximumPendingBytes,
            allowAbsent: expected == nil
        ) else { return nil }
        try Task.checkCancellation()
        guard let snapshot = try? PropertyListDecoder().decode(
            CompleteStyleUndoSnapshot.self, from: data
        ) else { throw EagleGuardianError.unreadable }
        let checkpoint = try makeCheckpoint(from: snapshot, allowEmptyComponents: true)
        guard matchesFile(at: url, stamp: stamp) else { throw EagleGuardianError.unreadable }
        try Task.checkCancellation()
        return (
            .init(url: url, fileStamp: stamp),
            .init(snapshot: snapshot, title: checkpoint.title)
        )
    }

    static func pendingReference(at url: URL) throws -> EagleGuardianPendingReference? {
        guard url.standardizedFileURL == pendingURL.standardizedFileURL else {
            throw EagleGuardianError.unreadable
        }
        let parent = url.deletingLastPathComponent()
        let directory = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard directory >= 0 else { throw EagleGuardianError.unreadable }
        defer { _ = Darwin.close(directory) }
        var openedParent = stat()
        var parentInfo = stat()
        guard Darwin.fstat(directory, &openedParent) == 0,
              Darwin.lstat(parent.path, &parentInfo) == 0,
              parentInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              parentInfo.st_dev == openedParent.st_dev,
              parentInfo.st_ino == openedParent.st_ino else {
            throw EagleGuardianError.unreadable
        }
        var info = stat()
        if Darwin.fstatat(directory, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw EagleGuardianError.unreadable
        }
        guard let stamp = EagleGuardianFileStamp(info: info),
              stamp.byteCount <= maximumPendingBytes else {
            throw EagleGuardianError.unreadable
        }
        var currentParent = stat()
        guard Darwin.lstat(parent.path, &currentParent) == 0,
              currentParent.st_dev == openedParent.st_dev,
              currentParent.st_ino == openedParent.st_ino else {
            throw EagleGuardianError.unreadable
        }
        return .init(url: url, fileStamp: stamp)
    }

    static func makeCheckpoint(
        from snapshot: CompleteStyleUndoSnapshot, allowEmptyComponents: Bool,
        archiveID: UUID? = nil
    ) throws -> EagleGuardianCheckpoint {
        guard allowEmptyComponents || !snapshot.changedComponents.isEmpty else {
            throw EagleGuardianError.unsafeSnapshot
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payload = try encoder.encode(snapshot)
        guard payload.count <= 192 * 1024 * 1024 else {
            throw EagleGuardianError.unsafeSnapshot
        }
        let files = snapshot.passcodeFiles +
            [snapshot.cardFile].compactMap { $0 } +
            (snapshot.wallpaperFilesToRestore ?? [])
        let manifest = files.map {
            EagleGuardianManifestEntry(
                path: $0.path, byteCount: $0.data.count,
                digest: EagleIntegrity.digest($0.data)
            )
        }
        let checkpoint = EagleGuardianCheckpoint(
            formatVersion: 1, id: archiveID ?? snapshot.transactionID ?? UUID(),
            createdAt: snapshot.createdAt,
            title: EagleLocalization.localized(
                snapshot.displayName ?? EagleLocalization.text(en: "Eagle change", es: "Cambio de Eagle")
            ),
            components: snapshot.changedComponents,
            snapshotPayload: payload,
            snapshotDigest: EagleIntegrity.digest(payload),
            manifest: manifest
        )
        _ = try checkpoint.verifiedSnapshot()
        return checkpoint
    }

    private static func readFile(
        at url: URL, expected: EagleGuardianFileStamp?, maximumBytes: Int
    ) throws -> Data? {
        try readFileWithStamp(at: url, expected: expected,
                              maximumBytes: maximumBytes, allowAbsent: false)?.0
    }

    private static func readFileWithStamp(
        at url: URL, expected: EagleGuardianFileStamp?, maximumBytes: Int,
        allowAbsent: Bool
    ) throws -> (Data, EagleGuardianFileStamp)? {
        let parent = url.deletingLastPathComponent()
        let directory = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard directory >= 0 else { throw EagleGuardianError.unreadable }
        defer { _ = Darwin.close(directory) }
        var openedDirectory = stat()
        var namedDirectory = stat()
        guard Darwin.fstat(directory, &openedDirectory) == 0,
              Darwin.lstat(parent.path, &namedDirectory) == 0,
              namedDirectory.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              openedDirectory.st_dev == namedDirectory.st_dev,
              openedDirectory.st_ino == namedDirectory.st_ino else {
            throw EagleGuardianError.unreadable
        }
        let descriptor = Darwin.openat(
            directory, url.lastPathComponent,
            O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
        )
        if descriptor < 0 {
            if allowAbsent && errno == ENOENT { return nil }
            throw EagleGuardianError.unreadable
        }
        defer { _ = Darwin.close(descriptor) }
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              let stamp = EagleGuardianFileStamp(info: before),
              stamp.byteCount <= maximumBytes,
              expected == nil || expected == stamp else {
            throw EagleGuardianError.unreadable
        }
        let expectedCount = Int(stamp.byteCount)
        // Legacy XML can be much larger than its re-encoded binary snapshot.
        // Keep a private, immediately unlinked copy for mapping; another path
        // cannot truncate this mapping while PropertyListDecoder reads it.
        var scratch: Int32 = -1
        if expectedCount > maximumInlineCopyBytes {
            let name = FileManager.default.temporaryDirectory
                .appendingPathComponent("EagleGuardian-XXXXXX").path
            var template = Array(name.utf8CString)
            scratch = template.withUnsafeMutableBufferPointer { buffer -> Int32 in
                guard let path = buffer.baseAddress else { return -1 }
                return Darwin.mkstemp(path)
            }
            guard scratch >= 0 else { throw EagleGuardianError.unreadable }
            let scratchURL = URL(fileURLWithPath: String(cString: template))
            let scratchIdentity = EagleOwnedFileIdentity(regularFileAt: scratchURL)
            let unlinked = template.withUnsafeBufferPointer { Darwin.unlink($0.baseAddress) }
            guard unlinked == 0, Darwin.fcntl(scratch, F_SETFD, FD_CLOEXEC) == 0 else {
                _ = scratchIdentity?.removeIfOwned(at: scratchURL)
                _ = Darwin.close(scratch)
                throw EagleGuardianError.unreadable
            }
        }
        defer { if scratch >= 0 { _ = Darwin.close(scratch) } }
        var data = Data()
        if scratch < 0 { data.reserveCapacity(expectedCount) }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var consumed = 0
        while consumed < expectedCount {
            try Task.checkCancellation()
            let remaining = min(buffer.count, expectedCount - consumed)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, remaining)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw EagleGuardianError.unreadable
            }
            guard count > 0 else { throw EagleGuardianError.unreadable }
            if scratch >= 0 {
                var written = 0
                while written < count {
                    try Task.checkCancellation()
                    let result = buffer.withUnsafeBytes {
                        Darwin.write(scratch, $0.baseAddress?.advanced(by: written), count - written)
                    }
                    if result < 0 {
                        if errno == EINTR { continue }
                        throw EagleGuardianError.unreadable
                    }
                    guard result > 0 else { throw EagleGuardianError.unreadable }
                    written += result
                }
            } else {
                data.append(contentsOf: buffer.prefix(count))
            }
            consumed += count
        }
        var extra: UInt8 = 0
        var extraCount: Int
        repeat { extraCount = Darwin.read(descriptor, &extra, 1) }
            while extraCount < 0 && errno == EINTR
        guard extraCount == 0 else {
            throw EagleGuardianError.unreadable
        }
        var after = stat()
        var namedFile = stat()
        var currentDirectory = stat()
        guard Darwin.fstat(descriptor, &after) == 0,
              EagleGuardianFileStamp(info: after) == stamp,
              Darwin.fstatat(directory, url.lastPathComponent, &namedFile, AT_SYMLINK_NOFOLLOW) == 0,
              EagleGuardianFileStamp(info: namedFile) == stamp,
              Darwin.lstat(parent.path, &currentDirectory) == 0,
              currentDirectory.st_dev == openedDirectory.st_dev,
              currentDirectory.st_ino == openedDirectory.st_ino else {
            throw EagleGuardianError.unreadable
        }
        try Task.checkCancellation()
        if scratch >= 0 {
            var scratchInfo = stat()
            guard Darwin.fsync(scratch) == 0,
                  Darwin.fstat(scratch, &scratchInfo) == 0,
                  scratchInfo.st_size == expectedCount,
                  let mapped = Darwin.mmap(nil, expectedCount, PROT_READ, MAP_PRIVATE, scratch, 0),
                  mapped != MAP_FAILED else { throw EagleGuardianError.unreadable }
            data = Data(bytesNoCopy: mapped, count: expectedCount,
                        deallocator: .custom { pointer, length in
                            _ = Darwin.munmap(pointer, length)
                        })
        }
        return (data, stamp)
    }
}

/// Serial background I/O keeps archive publication and recovery verification
/// away from the UI actor. Methods do not suspend inside a file transaction.
actor EagleGuardianIO {
    static let shared = EagleGuardianIO()
    private struct PublishedArchive {
        let url: URL
        let stamp: EagleGuardianFileStamp
    }
    private var latestByTransaction: [UUID: PublishedArchive] = [:]
    private var recentTransactions: [UUID] = []
    private let maximumTrackedTransactions = 32
    private let maximumStoredArchiveBytes: Int64 = 2 * 1024 * 1024 * 1024

    // A crash before the exclusive rename can leave an invisible stage. This
    // actor is the only Guardian archive writer in Eagle; keep cleanup bounded
    // and leave recent files alone in case another process still owns one.
    func cleanupStaleArchiveStages(in directoryURL: URL) {
        guard directoryURL.standardizedFileURL ==
                EagleGuardianRecoveryCodec.archiveDirectory.standardizedFileURL else { return }
        let directory = Darwin.open(
            directoryURL.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        )
        guard directory >= 0 else { return }
        defer { _ = Darwin.close(directory) }
        var openedDirectory = stat()
        var namedDirectory = stat()
        guard Darwin.fstat(directory, &openedDirectory) == 0,
              Darwin.lstat(directoryURL.path, &namedDirectory) == 0,
              openedDirectory.st_dev == namedDirectory.st_dev,
              openedDirectory.st_ino == namedDirectory.st_ino else { return }
        let scanDescriptor = Darwin.dup(directory)
        guard scanDescriptor >= 0 else { return }
        guard let stream = Darwin.fdopendir(scanDescriptor) else {
            _ = Darwin.close(scanDescriptor)
            return
        }
        defer { _ = Darwin.closedir(stream) }
        var scanned = 0
        var examined = 0
        while scanned < 256, examined < 64, let entry = Darwin.readdir(stream) {
            scanned += 1
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            guard name.hasPrefix(".archive-"), name.hasSuffix(".tmp"),
                  UUID(uuidString: String(name.dropFirst(9).dropLast(4))) != nil else {
                continue
            }
            examined += 1
            var info = stat()
            guard name.withCString({ Darwin.fstatat(directory, $0, &info, AT_SYMLINK_NOFOLLOW) }) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1,
                  info.st_size >= 0,
                  info.st_size <= EagleGuardianRecoveryCodec.maximumEncodedCheckpointBytes,
                  Date().timeIntervalSince1970 - TimeInterval(info.st_mtimespec.tv_sec) >= 60 else {
                continue
            }
            var currentDirectory = stat()
            var currentStage = stat()
            guard Darwin.lstat(directoryURL.path, &currentDirectory) == 0,
                  currentDirectory.st_dev == openedDirectory.st_dev,
                  currentDirectory.st_ino == openedDirectory.st_ino,
                  name.withCString({ Darwin.fstatat(directory, $0, &currentStage, AT_SYMLINK_NOFOLLOW) }) == 0,
                  EagleGuardianFileStamp(info: currentStage) == EagleGuardianFileStamp(info: info) else {
                continue
            }
            _ = name.withCString { Darwin.unlinkat(directory, $0, 0) }
        }
    }

    // Each commit gets a new UUID filename. An earlier checkpoint remains
    // available until the caller sees a fully published and verified successor.
    // Cancellation is honored before publication. Once rename succeeds, finish
    // the readback even if the caller is cancelled.
    func archive(
        _ snapshot: CompleteStyleUndoSnapshot, at url: URL, archiveID: UUID,
        maximumEncodedBytes: Int
    ) throws -> EagleOwnedFileIdentity {
        try Task.checkCancellation()
        // Release the intermediate snapshot plist before the staged file and
        // readback buffers are used. A large Guardian point can approach 196 MiB.
        let data: Data = try {
            let checkpoint = try EagleGuardianRecoveryCodec.makeCheckpoint(
                from: snapshot, allowEmptyComponents: false, archiveID: archiveID
            )
            guard url.deletingLastPathComponent().standardizedFileURL ==
                    EagleGuardianRecoveryCodec.archiveDirectory.standardizedFileURL,
                  url.pathExtension == "guardian",
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) == checkpoint.id else {
                throw EagleGuardianError.unreadable
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let encoded = try encoder.encode(checkpoint)
            guard !encoded.isEmpty, encoded.count <= maximumEncodedBytes else {
                throw EagleGuardianError.unsafeSnapshot
            }
            return encoded
        }()
        try Task.checkCancellation()
        let parent = url.deletingLastPathComponent()
        let directory = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard directory >= 0 else { throw EagleGuardianError.unreadable }
        defer { _ = Darwin.close(directory) }
        func directoryStillOwned() -> Bool {
            var opened = stat()
            var named = stat()
            return Darwin.fstat(directory, &opened) == 0 &&
                Darwin.lstat(parent.path, &named) == 0 &&
                opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
                named.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
                opened.st_dev == named.st_dev && opened.st_ino == named.st_ino
        }
        guard directoryStillOwned() else { throw EagleGuardianError.unreadable }
        guard archiveSpaceAvailable(in: directory, adding: data.count) else {
            throw EagleGuardianError.unsafeSnapshot
        }
        let temporary = ".archive-\(UUID().uuidString).tmp"
        let descriptor = temporary.withCString {
            Darwin.openat(directory, $0,
                          O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                          mode_t(0o600))
        }
        guard descriptor >= 0 else { throw EagleGuardianError.unreadable }
        var openedTemporary = stat()
        let temporaryOwned = Darwin.fstat(descriptor, &openedTemporary) == 0 &&
            openedTemporary.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            openedTemporary.st_nlink == 1
        let temporaryIdentity = EagleOwnedFileIdentity(openedTemporary)
        var published = false
        defer {
            _ = Darwin.close(descriptor)
            if !published && temporaryOwned {
                var named = stat()
                if Darwin.fstatat(directory, temporary, &named, AT_SYMLINK_NOFOLLOW) == 0,
                   named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                   named.st_nlink == 1,
                   EagleOwnedFileIdentity(named) == temporaryIdentity {
                    _ = temporary.withCString { Darwin.unlinkat(directory, $0, 0) }
                }
            }
        }
        guard temporaryOwned else { throw EagleGuardianError.unreadable }
        var offset = 0
        try data.withUnsafeBytes { buffer in
            guard let start = buffer.baseAddress else { throw EagleGuardianError.unreadable }
            while offset < buffer.count {
                try Task.checkCancellation()
                let count = Darwin.write(descriptor, start.advanced(by: offset),
                                         buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw EagleGuardianError.unreadable }
                offset += count
            }
        }
        guard sync(descriptor) else { throw EagleGuardianError.unreadable }
        let expectedDigest = Array(SHA256.hash(data: data))
        let stagedIdentity = try verifyArchiveBytes(
            in: directory, name: temporary, count: data.count, digest: expectedDigest
        )
        try Task.checkCancellation()
        guard directoryStillOwned() else { throw EagleGuardianError.unreadable }
        let renamed = temporary.withCString { source in
            url.lastPathComponent.withCString { destination in
                Darwin.renameatx_np(directory, source, directory, destination,
                                    UInt32(RENAME_EXCL))
            }
        }
        guard renamed == 0 else { throw EagleGuardianError.unreadable }
        published = true
        // Keep the published file on any later failure. It may be a recoverable
        // point, and the previous checkpoint was never replaced.
        guard sync(directory) else { throw EagleGuardianError.unreadable }
        let publishedIdentity = try verifyArchiveBytes(
            in: directory, name: url.lastPathComponent,
            count: data.count, digest: expectedDigest
        )
        guard publishedIdentity == stagedIdentity,
              directoryStillOwned() else { throw EagleGuardianError.unreadable }
        var publishedInfo = stat()
        guard Darwin.lstat(url.path, &publishedInfo) == 0,
              let publishedStamp = EagleGuardianFileStamp(info: publishedInfo),
              publishedStamp.identity == publishedIdentity else {
            throw EagleGuardianError.unreadable
        }
        if let transactionID = snapshot.transactionID {
            if let previous = latestByTransaction[transactionID],
               previous.url != url,
               EagleGuardianRecoveryCodec.matchesFile(
                   at: previous.url, stamp: previous.stamp
               ) {
                _ = previous.stamp.identity.removeIfOwned(at: previous.url)
            }
            latestByTransaction[transactionID] = PublishedArchive(
                url: url, stamp: publishedStamp
            )
            recentTransactions.removeAll { $0 == transactionID }
            recentTransactions.append(transactionID)
            if recentTransactions.count > maximumTrackedTransactions {
                let retired = recentTransactions.removeFirst()
                latestByTransaction.removeValue(forKey: retired)
            }
        }
        return publishedIdentity
    }

    private func archiveSpaceAvailable(in directory: Int32, adding bytes: Int) -> Bool {
        let scanDescriptor = Darwin.dup(directory)
        guard scanDescriptor >= 0 else { return false }
        guard let stream = Darwin.fdopendir(scanDescriptor) else {
            _ = Darwin.close(scanDescriptor)
            return false
        }
        defer { _ = Darwin.closedir(stream) }
        var scanned = 0
        var archiveCount = 0
        var totalBytes: Int64 = 0
        while true {
            errno = 0
            guard let entry = Darwin.readdir(stream) else {
                return errno == 0 &&
                    Int64(bytes) <= maximumStoredArchiveBytes - totalBytes
            }
            scanned += 1
            guard scanned <= 512 else { return false }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            let archiveName = name.hasSuffix(".guardian") &&
                UUID(uuidString: String(name.dropLast(9))) != nil
            let stageName = name.hasPrefix(".archive-") && name.hasSuffix(".tmp") &&
                UUID(uuidString: String(name.dropFirst(9).dropLast(4))) != nil
            guard archiveName || stageName else { continue }
            archiveCount += 1
            guard archiveCount < 128 else { return false }
            var info = stat()
            guard name.withCString({ Darwin.fstatat(directory, $0, &info, AT_SYMLINK_NOFOLLOW) }) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1,
                  info.st_size >= 0,
                  info.st_size <= maximumStoredArchiveBytes - totalBytes else {
                return false
            }
            totalBytes += info.st_size
        }
    }

    private func sync(_ descriptor: Int32) -> Bool {
        while Darwin.fsync(descriptor) != 0 {
            if errno != EINTR { return false }
        }
        return true
    }

    private func verifyArchiveBytes(
        in directory: Int32, name: String, count: Int, digest: [UInt8]
    ) throws -> EagleOwnedFileIdentity {
        let descriptor = name.withCString {
            Darwin.openat(directory, $0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard descriptor >= 0 else { throw EagleGuardianError.unreadable }
        defer { _ = Darwin.close(descriptor) }
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              let stamp = EagleGuardianFileStamp(info: before),
              stamp.byteCount == Int64(count) else {
            throw EagleGuardianError.unreadable
        }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var consumed = 0
        while consumed < count {
            let requestCount = min(buffer.count, count - consumed)
            let readCount = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, requestCount)
            }
            if readCount < 0 && errno == EINTR { continue }
            guard readCount > 0 else { throw EagleGuardianError.unreadable }
            hasher.update(data: Data(buffer.prefix(readCount)))
            consumed += readCount
        }
        var extra: UInt8 = 0
        var extraCount: Int
        repeat { extraCount = Darwin.read(descriptor, &extra, 1) }
            while extraCount < 0 && errno == EINTR
        guard extraCount == 0 else {
            throw EagleGuardianError.unreadable
        }
        var after = stat()
        var named = stat()
        guard Darwin.fstat(descriptor, &after) == 0,
              Darwin.fstatat(directory, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              EagleGuardianFileStamp(info: after) == stamp,
              EagleGuardianFileStamp(info: named) == stamp,
              Array(hasher.finalize()) == digest else {
            throw EagleGuardianError.unreadable
        }
        return stamp.identity
    }

    func inspectPending(at url: URL) -> EagleGuardianPendingStatus {
        do {
            guard let reference = try EagleGuardianRecoveryCodec.pendingReference(at: url) else {
                return .absent
            }
            if reference.fileStamp.byteCount <=
                EagleGuardianRecoveryCodec.maximumEagerPendingBytes {
                guard try EagleGuardianRecoveryCodec.readPending(
                    at: url, expected: reference.fileStamp
                ) != nil else { throw EagleGuardianError.unreadable }
            }
            return .present(reference)
        } catch is CancellationError {
            return .checking
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    func verify(_ source: EagleGuardianRestoreSource) throws -> EagleGuardianVerifiedRestore {
        try Task.checkCancellation()
        guard EagleGuardianRecoveryCodec.matchesSource(source) else {
            throw EagleGuardianError.unreadable
        }
        let result: EagleGuardianVerifiedRestore
        switch source {
        case .archive(let reference):
            let archive = try EagleGuardianRecoveryCodec.readArchive(
                at: reference.url, expected: reference.fileStamp
            )
            result = .init(snapshot: archive.snapshot, title: archive.checkpoint.title)
        case .pending(let reference):
            guard let pending = try EagleGuardianRecoveryCodec.readPending(
                at: reference.url, expected: reference.fileStamp
            ) else { throw EagleGuardianError.unreadable }
            result = pending.restore
        }
        guard EagleGuardianRecoveryCodec.matchesSource(source) else {
            throw EagleGuardianError.unreadable
        }
        try Task.checkCancellation()
        return result
    }

    func verifyDiscardPending(
        _ reference: EagleGuardianPendingReference
    ) throws -> EagleGuardianDiscardPreflight {
        _ = try verify(.pending(reference))
        let preflight = try EagleGuardianRecoveryCodec.validateDiscardCompanions()
        guard EagleGuardianRecoveryCodec.matchesSource(.pending(reference)),
              EagleGuardianRecoveryCodec.matchesDiscardCompanions(preflight) else {
            throw EagleGuardianError.unreadable
        }
        try Task.checkCancellation()
        return preflight
    }
}

@MainActor
final class EagleGuardianTransactionContext {
    static let shared = EagleGuardianTransactionContext()
    private var nextTransactionChangesLiveConfiguration = false
    private var sceneReservation: UUID?

    private init() {}

    func markLiveChange() {
        nextTransactionChangesLiveConfiguration = true
    }

    func consumeLiveChange() -> Bool {
        defer { nextTransactionChangesLiveConfiguration = false }
        return nextTransactionChangesLiveConfiguration
    }

    func reserveScene() -> UUID? {
        guard sceneReservation == nil else { return nil }
        let token = UUID()
        sceneReservation = token
        return token
    }

    func permitsStyleMutation(sceneToken: UUID?) -> Bool {
        sceneReservation == sceneToken
    }

    func releaseScene(_ token: UUID) {
        if sceneReservation == token { sceneReservation = nil }
    }
}

@MainActor
final class EagleGuardianStore: ObservableObject {
    static let shared = EagleGuardianStore()

    @Published private(set) var checkpoints: [EagleGuardianCheckpointReference] = []
    @Published private(set) var invalidCheckpointCount = 0
    @Published private(set) var additionalCheckpointCount = 0
    @Published private(set) var pendingStatus: EagleGuardianPendingStatus = .checking
    @Published private(set) var lastArchiveIssue: String?

    private let fm = FileManager.default
    private let directory: URL
    private let maximumCheckpoints = 12
    private let maximumScannedFiles = 64
    private let maximumEncodedCheckpointBytes = 196 * 1024 * 1024
    private let maximumEagerVerificationBytes = 8 * 1024 * 1024
    private let maximumEagerRefreshBytes = 16 * 1024 * 1024
    private let maximumEagerRefreshCount = 16
    private var eligibleReferences: [EagleGuardianCheckpointReference] = []
    private var pendingInspectionTask: Task<Void, Never>?
    private var pendingInspectionID = UUID()

    private init() {
        directory = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Eagle", isDirectory: true)
            .appendingPathComponent("Guardian", isDirectory: true)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        refresh()
        let archiveDirectory = directory
        Task { await EagleGuardianIO.shared.cleanupStaleArchiveStages(in: archiveDirectory) }
    }

    func refreshPending(retryImport: Bool = false) {
        pendingInspectionTask?.cancel()
        let inspectionID = UUID()
        pendingInspectionID = inspectionID
        pendingStatus = .checking
        pendingInspectionTask = Task {
            let status: EagleGuardianPendingStatus
            do {
                try await EagleStyleRecoveryStorage.shared.prepareInBackground(retry: retryImport)
                try Task.checkCancellation()
                let url = try EagleStyleRecoveryStorage.shared.url(for: .pendingChange)
                status = await EagleGuardianIO.shared.inspectPending(at: url)
            } catch is CancellationError {
                return
            } catch {
                status = .failure(error.localizedDescription)
            }
            guard !Task.isCancelled, pendingInspectionID == inspectionID else { return }
            pendingStatus = status
            pendingInspectionTask = nil
        }
    }

    func statusTitle(hasPendingIssue: Bool) -> String {
        if invalidCheckpointCount > 0 || hasPendingIssue || lastArchiveIssue != nil {
            return EagleLocalization.text(en: "Action needed", es: "Requiere atención")
        }
        return EagleLocalization.text(en: "Recovery points available", es: "Puntos de recuperación disponibles")
    }

    func reportArchiveIssue(_ error: Error) {
        lastArchiveIssue = EagleLocalization.text(
            en: "The latest recovery point could not be saved. Restore saved appearance remains available in Settings.",
            es: "No se pudo guardar el último punto de recuperación. Restaurar apariencia guardada sigue disponible en Ajustes."
        ) + " \(error.localizedDescription)"
    }

    func clearArchiveIssue() {
        lastArchiveIssue = nil
    }

    func archive(_ snapshot: CompleteStyleUndoSnapshot) async throws {
        guard !snapshot.changedComponents.isEmpty else { return }
        let archiveID = UUID()
        let url = fileURL(for: archiveID)
        _ = try await EagleGuardianIO.shared.archive(
            snapshot, at: url, archiveID: archiveID,
            maximumEncodedBytes: maximumEncodedCheckpointBytes
        )
        pruneIfNeeded(preserving: url.lastPathComponent)
    }

    func refresh() {
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let candidates = urls.filter { $0.pathExtension == "guardian" }.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (left ?? .distantPast) > (right ?? .distantPast)
        }
        var valid: [EagleGuardianCheckpointReference] = []
        var invalid = 0
        var eagerBytes = 0
        var eagerCount = 0
        for url in candidates.prefix(maximumScannedFiles) {
            var info = stat()
            guard let namedID = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  Darwin.lstat(url.path, &info) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1,
                  info.st_size > 0,
                  info.st_size <= maximumEncodedCheckpointBytes,
                  let identity = EagleOwnedFileIdentity(regularFileAt: url) else {
                invalid += 1
                continue
            }
            let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let canVerifyNow = info.st_size <= maximumEagerVerificationBytes &&
                eagerCount < maximumEagerRefreshCount &&
                eagerBytes + Int(info.st_size) <= maximumEagerRefreshBytes
            if !canVerifyNow {
                valid.append(.init(
                    id: url.lastPathComponent, url: url, identity: identity,
                    title: info.st_size > maximumEagerVerificationBytes
                        ? EagleLocalization.text(en: "Large recovery point", es: "Punto de recuperación grande")
                        : EagleLocalization.text(en: "Recovery point awaiting verification", es: "Punto pendiente de verificación"),
                    createdAt: modifiedAt, components: [], manifestCount: nil,
                    verifiedByteCount: nil, fileByteCount: info.st_size,
                    fileModifiedSeconds: Int64(info.st_mtimespec.tv_sec),
                    fileModifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
                    fileChangedSeconds: Int64(info.st_ctimespec.tv_sec),
                    fileChangedNanoseconds: Int64(info.st_ctimespec.tv_nsec),
                    verifiedAtRefresh: false
                ))
                continue
            }
            eagerBytes += Int(info.st_size)
            eagerCount += 1
            do {
                let checkpoint = try readVerifiedCheckpoint(at: url)
                guard checkpoint.id == namedID else { throw EagleGuardianError.integrity }
                valid.append(.init(
                    id: url.lastPathComponent, url: url, identity: identity,
                    title: checkpoint.title, createdAt: checkpoint.createdAt,
                    components: checkpoint.components,
                    manifestCount: checkpoint.manifest.count,
                    verifiedByteCount: Int64(checkpoint.verifiedByteCount),
                    fileByteCount: info.st_size,
                    fileModifiedSeconds: Int64(info.st_mtimespec.tv_sec),
                    fileModifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
                    fileChangedSeconds: Int64(info.st_ctimespec.tv_sec),
                    fileChangedNanoseconds: Int64(info.st_ctimespec.tv_nsec),
                    verifiedAtRefresh: true
                ))
            } catch { invalid += 1 }
        }
        // A restored snapshot can carry an older createdAt. Timeline and
        // pruning follow the time its archive was actually published.
        eligibleReferences = valid.sorted {
            let left = ($0.fileModifiedSeconds, $0.fileModifiedNanoseconds)
            let right = ($1.fileModifiedSeconds, $1.fileModifiedNanoseconds)
            if left != right { return left > right }
            return $0.id > $1.id
        }
        checkpoints = Array(eligibleReferences.prefix(maximumCheckpoints))
        additionalCheckpointCount = max(0, eligibleReferences.count - maximumCheckpoints) +
            max(0, candidates.count - maximumScannedFiles)
        invalidCheckpointCount = invalid
        refreshPending()
    }

    private func matchesListedFile(_ reference: EagleGuardianCheckpointReference) -> Bool {
        EagleGuardianRecoveryCodec.matchesFile(at: reference.url, stamp: reference.fileStamp)
    }

    private func readVerifiedCheckpoint(
        at url: URL, expected: EagleGuardianCheckpointReference? = nil
    ) throws -> EagleGuardianCheckpoint {
        try EagleGuardianRecoveryCodec.readArchive(
            at: url, expected: expected?.fileStamp
        ).checkpoint
    }

    func delete(_ reference: EagleGuardianCheckpointReference) {
        guard reference.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL,
              matchesListedFile(reference) else {
            refresh()
            return
        }
        _ = reference.identity.removeIfOwned(at: reference.url)
        refresh()
    }

    func discardPendingRecovery(
        _ reference: EagleGuardianPendingReference,
        preflight: EagleGuardianDiscardPreflight
    ) throws {
        defer { refresh() }
        guard try EagleStyleRecoveryStorage.shared.url(for: .pendingChange)
                .standardizedFileURL == reference.url.standardizedFileURL,
              EagleGuardianRecoveryCodec.matchesDiscardCompanions(preflight),
              EagleGuardianRecoveryCodec.matchesSource(.pending(reference)),
              reference.fileStamp.identity.removeIfOwned(at: reference.url) else {
            throw EagleGuardianError.unreadable
        }
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("guardian")
    }

    private func pruneIfNeeded(preserving latestID: String? = nil) {
        refresh()
        // Pruning is only part of a successful new archive, never refresh.
        // Large points use filesystem mtime as display metadata until they are
        // opened; comparing that with a decoded createdAt could delete the
        // wrong original. Keep them and all unscanned files for manual review.
        guard additionalCheckpointCount > 0,
              eligibleReferences.allSatisfy(\.verifiedAtRefresh),
              additionalCheckpointCount == eligibleReferences.count - maximumCheckpoints else {
            return
        }
        let newestVisibleStamp = eligibleReferences.first.map {
            ($0.fileModifiedSeconds, $0.fileModifiedNanoseconds)
        }
        var examined = 0
        for reference in eligibleReferences.dropFirst(maximumCheckpoints) {
            let stamp = (reference.fileModifiedSeconds, reference.fileModifiedNanoseconds)
            if reference.id == latestID ||
                (newestVisibleStamp.map { stamp.0 == $0.0 && stamp.1 == $0.1 } ?? false) {
                continue
            }
            guard examined < 8 else { break }
            examined += 1
            guard matchesListedFile(reference),
                  (try? readVerifiedCheckpoint(at: reference.url, expected: reference)) != nil,
                  matchesListedFile(reference) else { continue }
            _ = reference.identity.removeIfOwned(at: reference.url)
        }
        refresh()
    }
}

// MARK: - Live values a recovery point brings back

extension EagleSceneComponent {
    var localizedName: String {
        switch self {
        case .wallpaper: return EagleLocalization.text(en: "Wallpaper", es: "Fondo")
        case .passcode: return EagleLocalization.text(en: "Passcode", es: "Código")
        case .card: return EagleLocalization.text(en: "Wallet card", es: "Tarjeta de Wallet")
        case .dockLayout: return EagleLocalization.text(en: "Dock layout", es: "Diseño del Dock")
        case .icons: return EagleLocalization.text(en: "Icons", es: "Iconos")
        case .islandAura: return "Dynamic Island Aura"
        case .dockAura: return "Dock Aura"
        }
    }
}

extension EagleSceneResultState {
    var localizedName: String {
        switch self {
        case .pending: return EagleLocalization.text(en: "Pending", es: "Pendiente")
        case .applied: return EagleLocalization.text(en: "Applied", es: "Aplicado")
        case .skipped: return EagleLocalization.text(en: "Skipped", es: "Omitido")
        case .failed: return EagleLocalization.text(en: "Failed", es: "Falló")
        }
    }
}

@MainActor
final class EagleLiveConfigurationController {
    static let shared = EagleLiveConfigurationController()

    private init() {}

    func applyForScene(
        dockCapacity: Int?,
        iconThemeNames: [String]?,
        iconShapeRaw: String?,
        applyIcons: Bool
    ) async -> [EagleSceneComponentResult] {
        let iconManager = IconThemeManager.shared
        let availableNames = Set(iconManager.themes.map(\.name))
        let requestedNames = iconThemeNames ?? []
        let validNames = requestedNames.filter { availableNames.contains($0) }
        var results: [EagleSceneComponentResult] = []
        let extendedDockMayBeActive = UserDefaults.standard.bool(
            forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey
        )
        var validDockCapacity = EagleStoredThemeValues.sceneDockCapacity(
            dockCapacity, extendedMayBeActive: extendedDockMayBeActive
        )
        let requestedShape = iconShapeRaw.flatMap(EagleIconShape.init(rawValue:))
        let extendedDockBlockedDetail = EagleLocalization.text(
            en: "An extended Dock capacity may be active. Apply a standard Dock capacity in Dock before restoring it.",
            es: "Puede haber una capacidad ampliada del Dock activa. Aplica una capacidad estándar en Dock antes de restaurarla."
        )

        if extendedDockMayBeActive && dockCapacity != nil {
            results.append(.init(
                component: .dockLayout,
                state: .failed,
                detail: extendedDockBlockedDetail
            ))
        } else if dockCapacity != nil && validDockCapacity == nil {
            results.append(.init(
                component: .dockLayout,
                state: .failed,
                detail: EagleLocalization.text(
                    en: "The saved Dock capacity is outside the supported 4–6 range.",
                    es: "La capacidad guardada del Dock está fuera del rango compatible de 4 a 6."
                )
            ))
        }
        if iconThemeNames != nil {
            iconManager.selectedThemeNames = validNames
            iconManager.saveSelection()
        }
        if let shape = requestedShape {
            iconManager.selectedIconShape = shape
        } else if iconShapeRaw != nil {
            results.append(.init(
                component: .icons,
                state: .failed,
                detail: EagleLocalization.text(
                    en: "The saved icon shape is no longer recognized.",
                    es: "La forma de iconos guardada ya no se reconoce."
                )
            ))
        }

        var shouldApplyDock = validDockCapacity != nil
        let shouldApplyIcons = applyIcons && (iconShapeRaw == nil || requestedShape != nil)
        guard shouldApplyDock || shouldApplyIcons else {
            return results
        }
        guard EagleAccessManager.shared.dsready else {
            if shouldApplyDock {
                results.append(.init(
                    component: .dockLayout,
                    state: .pending,
                    detail: EagleLocalization.text(en: "Waiting for Prepare access.", es: "Esperando que prepares el acceso.")
                ))
            }
            if shouldApplyIcons {
                results.append(.init(
                    component: .icons,
                    state: .pending,
                    detail: EagleLocalization.text(en: "Waiting for Prepare access.", es: "Esperando que prepares el acceso.")
                ))
            }
            return results
        }
        if let capacity = validDockCapacity,
           let preparedAccess = EagleAccessManager.shared.preparedSpringBoardAuraAccess {
            let manager = EagleAccessManager.shared
            let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
            var result: Int32 = -100
            if targetPID > 0, targetPID != EagleSpringBoardProcessIdentity.busyPID,
               UIApplication.shared.applicationState == .active,
               !manager.dsrunning, !manager.rcrunning, !manager.vfsrunning,
               !manager.sbxrunning, !manager.fileopinprogress, !manager.rcSafetyLocked,
               !UserDefaults.standard.bool(forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey) {
                let accessBox = EagleSpringBoardAuraAccessBox(preparedAccess)
                result = await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        continuation.resume(returning: accessBox.value.applyDockCapacity(Int32(capacity)))
                    }
                }
            }
            let currentPID = EagleAuraStudioAccess.currentSpringBoardPID()
            let applied = result == 0 && targetPID > 0 && currentPID == targetPID
            if applied {
                UserDefaults.standard.set(capacity, forKey: "eagle.dock.capacity")
                UserDefaults.standard.set(false, forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey)
            }
            results.append(.init(
                component: .dockLayout,
                state: applied ? .applied : .failed,
                detail: applied
                    ? EagleLocalization.text(
                        en: "SpringBoard confirmed the \(capacity)-icon Dock capacity. Check the Home Screen for the visible result.",
                        es: "SpringBoard confirmó la capacidad de \(capacity) iconos en el Dock. Comprueba el resultado visible en Inicio."
                    )
                    : EagleLocalization.text(
                        en: "The prepared Dock request was not verified (result \(result)).",
                        es: "No se verificó la solicitud del Dock preparado (resultado \(result))."
                    )
            ))
            validDockCapacity = nil
            shouldApplyDock = false
            if !shouldApplyIcons { return results }
        }
        guard await prepareSpringBoardSession(), let process = EagleAccessManager.shared.sbProc else {
            let detail = EagleLocalization.text(
                en: "SpringBoard was unavailable; no live value was reported as applied.",
                es: "SpringBoard no estuvo disponible; ningún valor en vivo se marcó como aplicado."
            )
            if shouldApplyDock {
                results.append(.init(component: .dockLayout, state: .failed, detail: detail))
            }
            if shouldApplyIcons {
                results.append(.init(component: .icons, state: .failed, detail: detail))
            }
            return results
        }

        if let validDockCapacity {
            let mgr = EagleAccessManager.shared
            let operationLabel = "Scene Dock capacity \(UUID().uuidString)"
            if !mgr.beginExclusiveRemoteCall(label: operationLabel, expectedSession: process) {
                results.append(.init(
                    component: .dockLayout,
                    state: .failed,
                    detail: mgr.rcLastError ?? EagleLocalization.text(
                        en: "The Dock session is busy or unavailable.",
                        es: "La sesión del Dock está ocupada o no está disponible."
                    )
                ))
            } else {
                defer { mgr.endExclusiveRemoteCall(label: operationLabel) }
                // Preparation yields the main actor. Recheck the extended marker
                // while owning the same RemoteCall reservation as Dock.
                if UserDefaults.standard.bool(forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey) {
                    results.append(.init(
                        component: .dockLayout,
                        state: .failed,
                        detail: extendedDockBlockedDetail
                    ))
                } else {
                    let processBox = EagleRemoteCallBox(process)
                    let result: Int32 = await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .userInitiated).async {
                            continuation.resume(returning: EagleRemoteSpringBoardEffects().setDockIconCount(
                                session: processBox.value,
                                count: Int32(validDockCapacity)
                            ))
                        }
                    }
                    let healthy = process.isHealthy && !process.lastCallTimedOut
                    if !healthy {
                        mgr.quarantineRemoteCall(reason: "Scene Dock capacity session failed verification")
                    }
                    let applied = result == 0 && healthy
                    if applied {
                        UserDefaults.standard.set(validDockCapacity, forKey: "eagle.dock.capacity")
                        UserDefaults.standard.set(
                            false, forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey
                        )
                    }
                    results.append(.init(
                        component: .dockLayout,
                        state: applied ? .applied : .failed,
                        detail: applied
                            ? EagleLocalization.text(
                                en: "SpringBoard reported success for the \(validDockCapacity)-icon Dock request. Check the visible result on the Home Screen; it can vary by iOS version.",
                                es: "SpringBoard informó que la solicitud de \(validDockCapacity) iconos para el Dock tuvo éxito. Comprueba el resultado visible en la pantalla de inicio; puede variar según la versión de iOS."
                            )
                            : EagleLocalization.text(en: "Dock returned result \(result) and was not verified.", es: "El Dock devolvió el resultado \(result) y no fue verificado.")
                    ))
                }
            }
        }

        if shouldApplyIcons {
            if !requestedNames.isEmpty, validNames.isEmpty, iconShapeRaw == nil {
                results.append(.init(
                    component: .icons,
                    state: .skipped,
                    detail: EagleLocalization.text(
                        en: "None of the saved icon themes are installed.",
                        es: "Ninguno de los temas de iconos guardados está instalado."
                    )
                ))
                return results
            }
            let result: Result<EagleLiveIconResult, Error> = await withCheckedContinuation { continuation in
                iconManager.applyLiveIcons { continuation.resume(returning: $0) }
            }
            switch result {
            case .success(let value):
                let verifiedRequestedTheme = requestedNames.isEmpty || value.themedIconCount > 0
                let missingSuffix = requestedNames.count == validNames.count
                    ? ""
                    : EagleLocalization.text(en: " Some referenced themes were not installed.", es: " Algunos temas referenciados no estaban instalados.")
                results.append(.init(
                    component: .icons,
                    state: verifiedRequestedTheme ? .applied : .failed,
                    detail: verifiedRequestedTheme
                        ? EagleLocalization.text(
                            en: "\(value.shapedIconCount) Home Screen icons were verified; \(value.themedIconCount) received theme artwork.",
                            es: "Se verificaron \(value.shapedIconCount) iconos de inicio; \(value.themedIconCount) recibieron el tema."
                        ) + missingSuffix
                        : EagleLocalization.text(
                            en: "The icon shape was verified, but no requested theme artwork was applied.",
                            es: "La forma de los iconos se verificó, pero no se aplicó el tema solicitado."
                        )
                ))
            case .failure(let error):
                results.append(.init(
                    component: .icons,
                    state: .failed,
                    detail: error.localizedDescription
                ))
            }
        }
        return results
    }

    private func prepareSpringBoardSession() async -> Bool {
        let mgr = EagleAccessManager.shared
        if mgr.rcready, mgr.sbProc != nil { return true }
        return await withCheckedContinuation { continuation in
            mgr.rcinit(process: "SpringBoard") { success in
                continuation.resume(returning: success || (mgr.rcready && mgr.sbProc != nil))
            }
        }
    }
}

private final class EagleRemoteCallBox: @unchecked Sendable {
    let value: RemoteCall

    init(_ value: RemoteCall) {
        self.value = value
    }
}

// MARK: - Eagle System

/// What Eagle has on the iPhone now: the Island and the Dock with their real artwork, and each one opens the
/// tool that changes it or takes it off. Recovery is here only while there is something to recover: nothing
/// makes new points any more, but whoever has old ones must reach them.
struct EagleSystemView: View {
    private enum Part { case now, pages, guardian }

    @ObservedObject private var guardian = EagleGuardianStore.shared
    @ObservedObject private var dockGallery = EagleGalleryServices.dock
    @ObservedObject private var files = EagleCustomMediaLibrary.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var island: EagleSurfaceTheme?
    @State private var dock: EagleSurfaceTheme?
    @State private var islandThemes: [IslandLiveTheme] = []
    @State private var namePages = 0
    @State private var iconPages = 0
    @State private var processVerified = false
    @State private var themeReadID = UUID()
    /// The reading that has had time to be verified: until then nothing is said about it.
    @State private var settledReadID: UUID?
    /// What the tools had saved when it was last read.
    @State private var saved: [String] = []
    @State private var attention = false
    /// Off while one of its tools is open: what each row opens depends on what is read here, so reading then
    /// would change the open tool for another.
    @State private var inFront = false

    /// A gallery can still be applying when the person comes back here from it.
    private static let changes = NotificationCenter.default
        .publisher(for: UserDefaults.didChangeNotification)
        .receive(on: DispatchQueue.main)

    private static let hasIsland = EagleDynamicIslandCompatibility.current.availability != .unsupported

    /// Nil while Guardian is still looking at an interrupted change.
    private var needsAttention: Bool? {
        if guardian.lastArchiveIssue != nil || guardian.invalidCheckpointCount > 0 { return true }
        switch guardian.pendingStatus {
        case .checking: return nil
        case .absent: return false
        case .present, .failure: return true
        }
    }

    private var hasPoints: Bool {
        !guardian.checkpoints.isEmpty || guardian.additionalCheckpointCount > 0
    }

    /// Guardian is always here, and comes first when it needs the person.
    private var parts: [Part] { attention ? [.guardian, .now, .pages] : [.now, .pages, .guardian] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(parts, id: \.self) { part in
                    switch part {
                    case .now: onNow
                    case .pages: homePages
                    case .guardian: guardianRow
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .eagleScreenBackdrop()
        .navigationTitle("Eagle System")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            inFront = true
            attention = needsAttention ?? attention
            guardian.refresh()
            readThemes()
        }
        .onChange(of: needsAttention) { if let known = $0 { attention = known } }
        .onDisappear {
            inFront = false
            themeReadID = UUID()
        }
        .onChange(of: scenePhase) { if inFront, $0 == .active { readThemes() } }
        .onReceive(Self.changes) { _ in
            if inFront, EagleSurfaceTheme.saved() != saved { readThemes() }
        }
        .task(id: themeReadID) {
            guard inFront else { return }
            let expectedID = themeReadID
            let expectedSaved = saved
            let running: Int32 = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: EagleAuraStudioAccess.currentSpringBoardPID())
                }
            }
            guard !Task.isCancelled, inFront, themeReadID == expectedID,
                  EagleSurfaceTheme.saved() == expectedSaved else { return }
            show(EagleSurfaceTheme.read(currentPID: running))
        }
        .task(id: themeReadID) {
            let expectedID = themeReadID
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { settledReadID = expectedID }
        }
        .refreshable { readThemes() }
        .task(id: island) {
            guard case .gallery(let id) = island, !islandThemes.contains(where: { $0.id == id }),
                  let catalog = try? await IslandLiveMedia.loadCatalog() else { return }
            islandThemes = catalog.themes
        }
        .task(id: dock) {
            guard case .gallery = dock else { return }
            // Dock Gallery shares this list: leaving the screen must not cut its download short.
            Task { await dockGallery.load() }
        }
    }

    @ViewBuilder
    private var onNow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(en: "On now", es: "Puesto ahora"))
                .font(.headline)
                .eagleBackdropText()
                .padding(.horizontal, 2)
                .accessibilityAddTraits(.isHeader)

            surface {
                if Self.hasIsland || island != nil {
                    NavigationLink { islandTool } label: {
                        themeRow(EagleLocalization.text(en: "Island", es: "Isla"), islandName) {
                            EagleSystemIsland(theme: island, artwork: islandArtwork, file: ownFile(island))
                        }
                    }
                    Divider().padding(.horizontal, 18)
                }
                NavigationLink { dockTool } label: {
                    themeRow("Dock", dockName) {
                        EagleSystemDock(theme: dock, artwork: dockArtwork, file: ownFile(dock))
                    }
                }
            }

            if isUnverified {
                Text(EagleLocalization.text(
                    en: "Showing the last saved themes. The current Home Screen state could not be verified. Pull down to check again.",
                    es: "Se muestran los últimos temas guardados. No se pudo verificar el estado actual de Inicio. Desliza hacia abajo para comprobarlo de nuevo."
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            } else if island != nil || dock != nil {
                Text(EagleLocalization.text(
                    en: "Restarting the iPhone returns the Island and the Dock to their original look.",
                    es: "Al reiniciar el iPhone, la Isla y el Dock vuelven a su aspecto original."
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            }
        }
    }

    @ViewBuilder
    private var homePages: some View {
        if namePages > 0 || iconPages > 0 {
            surface {
                if namePages > 0 {
                    NavigationLink { HomeLabelColorView() } label: {
                        row(EagleLocalization.text(en: "App Name Color", es: "Color de nombres"), pages(namePages))
                    }
                }
                if namePages > 0 && iconPages > 0 { Divider().padding(.leading, 18) }
                if iconPages > 0 {
                    NavigationLink { HomeIconNeonView() } label: {
                        row(EagleLocalization.text(en: "Home Icon Neon", es: "Neón de iconos"), pages(iconPages))
                    }
                }
            }
        }
    }

    // MARK: What is on

    private var isUnverified: Bool { !processVerified && settledReadID == themeReadID }

    /// Show saved artwork immediately, then verify its process through the same
    /// engine-aware lookup as Apply. This read never prepares or applies a theme.
    private func readThemes() {
        saved = EagleSurfaceTheme.saved()
        show(EagleSurfaceTheme.read(currentPID: -1))
        themeReadID = UUID()
    }

    private func show(_ readings: EagleSurfaceTheme.Readings) {
        island = readings.island
        dock = readings.dock
        namePages = readings.namePages
        iconPages = readings.iconPages
        processVerified = readings.processVerified
    }

    private var islandArtwork: IslandGalleryArtwork? {
        switch island {
        case .gallery(let id):
            return islandThemes.first { $0.id == id }.map { IslandGalleryArtwork(style: .singularityLive, liveTheme: $0) }
        case .style(let mode):
            return IslandGalleryStyle(rawValue: mode).map { IslandGalleryArtwork(style: $0) }
        default:
            return nil
        }
    }

    private var dockArtwork: EagleDockGalleryTheme? {
        guard case .gallery(let id) = dock else { return nil }
        return dockGallery.themes.first { $0.id == id }
    }

    private func ownFile(_ theme: EagleSurfaceTheme?) -> EagleCustomMediaAsset? {
        guard case .own(let id) = theme else { return nil }
        return files.items.first { $0.id == id }
    }

    private var islandName: String { islandArtwork?.title ?? name(of: island) }
    private var dockName: String { dockArtwork?.localizedTitle ?? name(of: dock) }

    private func name(of theme: EagleSurfaceTheme?) -> String {
        switch theme {
        case nil:
            return !isUnverified ? "Original" : EagleLocalization.text(
                en: "No saved theme", es: "Sin tema guardado"
            )
        case .own: return EagleLocalization.text(en: "Your file", es: "Tu archivo")
        case .aura(let mode, _, _, _):
            return "Aura Studio · " + mode.title(localizedText: { EagleLocalization.text(en: $0, es: $1) })
        case .gallery, .style, .other: return EagleLocalization.text(en: "Eagle theme", es: "Tema de Eagle")
        }
    }

    private var islandTool: some View {
        EagleSystemTool(aura: Self.isAura(island) ? .island : nil) { IslandGalleryView() }
    }

    private var dockTool: some View {
        EagleSystemTool(aura: Self.isAura(dock) ? .dock : nil) { DockGalleryView() }
    }

    private static func isAura(_ theme: EagleSurfaceTheme?) -> Bool {
        if case .aura = theme { return true }
        return false
    }

    private func pages(_ count: Int) -> String {
        count == 1
            ? EagleLocalization.text(en: "1 Home page", es: "1 página de inicio")
            : EagleLocalization.text(en: "\(count) Home pages", es: "\(count) páginas de inicio")
    }

    // MARK: Guardian

    private var guardianRow: some View {
        surface {
            NavigationLink { EagleGuardianView() } label: {
                row("Guardian", guardianDetail, warning: attention)
            }
        }
    }

    private var guardianDetail: String {
        if attention { return guardian.statusTitle(hasPendingIssue: true) }
        return hasPoints
            ? EagleLocalization.text(en: "Recovery points available", es: "Puntos de recuperación disponibles")
            : EagleLocalization.text(en: "No recovery points", es: "No hay puntos de recuperación")
    }

    // MARK: Pieces

    private func surface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .buttonStyle(EaglePressableStyle(kind: .row))
            .eagleSystemSurface(colorScheme)
    }

    private func themeRow<Picture: View>(
        _ place: String, _ name: String, @ViewBuilder picture: () -> Picture
    ) -> some View {
        VStack(spacing: 22) {
            picture().frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place).font(.subheadline).foregroundStyle(.secondary)
                    Text(name).font(.headline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                EagleEnterArrow()
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, _ detail: String, warning: Bool = false) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(detail).font(.subheadline).foregroundStyle(warning ? Color.orange : .secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            EagleEnterArrow()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The tool that a surface opens. It stays the one it was when it opened: taking an aura off in Aura Studio must
/// not change that screen for a gallery.
private struct EagleSystemTool<Gallery: View>: View {
    @State private var aura: EagleAuraStudioTarget?
    private let gallery: Gallery

    init(aura: EagleAuraStudioTarget?, @ViewBuilder gallery: () -> Gallery) {
        _aura = State(initialValue: aura)
        self.gallery = gallery()
    }

    var body: some View {
        if let aura { EagleSystemAuraStudio(target: aura) } else { gallery }
    }
}

/// Aura Studio on the part that was tapped, not on the one that was edited last.
private struct EagleSystemAuraStudio: View {
    let target: EagleAuraStudioTarget
    @AppStorage("eagle.auraStudio.editingTarget") private var editingTarget = EagleAuraStudioTarget.island.rawValue
    @AppStorage("eagle.auraStudio.editingIcons") private var editingIcons = false
    @State private var opened = false

    var body: some View {
        AuraStudioView().onAppear {
            guard !opened else { return }
            opened = true
            editingIcons = false
            editingTarget = target.rawValue
        }
    }
}

private extension View {
    /// The card that both screens of Eagle System are made of: the same as in the main tabs.
    func eagleSystemSurface(_ colorScheme: ColorScheme) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
            }
            .eagleSurfaceShadow(cornerRadius: 22)
    }
}

// MARK: - Guardian screen

/// The recovery points that are left, and a change that was cut short, if there is one. Restoring, verifying and
/// deleting are Guardian's; this is only how it looks.
struct EagleGuardianView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var guardian = EagleGuardianStore.shared
    @ObservedObject private var styleManager = CompleteStyleManager.shared
    @State private var restoreCandidate: EagleGuardianRestoreSource?
    @State private var deleteCandidate: EagleGuardianCheckpointReference?
    @State private var loadError: String?
    @State private var verificationTask: Task<Void, Never>?
    @State private var verificationToken: UUID?
    @State private var verifyingID: String?
    /// It is usually checked at once: only when it takes longer does it say so.
    @State private var isSlow = false

    var body: some View {
        let pendingIssue = guardian.pendingStatus.errorMessage
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let issue = pendingIssue {
                    issueCard(EagleLocalization.text(en: "Action needed", es: "Requiere atención"), issue) {
                        guardian.refreshPending(retryImport: true)
                    }
                } else if case .present(let reference) = guardian.pendingStatus {
                    pendingCard(reference)
                } else if case .checking = guardian.pendingStatus, isSlow {
                    ProgressView(EagleLocalization.text(en: "Checking…", es: "Comprobando…"))
                        .frame(maxWidth: .infinity)
                }

                if let issue = guardian.lastArchiveIssue {
                    issueCard(EagleLocalization.text(
                        en: "Recovery point unavailable", es: "Punto de recuperación no disponible"
                    ), issue)
                }
                if guardian.invalidCheckpointCount > 0 {
                    issueCard(EagleLocalization.text(en: "Action needed", es: "Requiere atención"), EagleLocalization.text(
                        en: "\(guardian.invalidCheckpointCount) unreadable point(s) remain on disk for review.",
                        es: "\(guardian.invalidCheckpointCount) punto(s) ilegibles permanecen en el disco para revisión."
                    ))
                }

                if !guardian.checkpoints.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(guardian.checkpoints) { checkpoint in
                            checkpointRow(checkpoint)
                            if checkpoint.id != guardian.checkpoints.last?.id { Divider().padding(.leading, 18) }
                        }
                    }
                    .eagleSystemSurface(colorScheme)
                } else if case .absent = guardian.pendingStatus, guardian.lastArchiveIssue == nil,
                          guardian.invalidCheckpointCount == 0 {
                    Text(EagleLocalization.text(en: "No recovery points", es: "No hay puntos de recuperación"))
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 220)
                }

                guardianRules
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .eagleScreenBackdrop()
        .navigationTitle("Guardian")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { guardian.refresh() }
        .task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            isSlow = true
        }
        .onDisappear {
            cancelVerification()
            restoreCandidate = nil
        }
        .refreshable { guardian.refresh() }
        .confirmationDialog(
            EagleLocalization.text(en: "Restore this recovery point?", es: "¿Restaurar este punto?"),
            isPresented: Binding(
                get: { restoreCandidate != nil },
                set: { if !$0 { restoreCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(EagleLocalization.text(en: "Restore verified state", es: "Restaurar estado verificado")) {
                if let restoreCandidate {
                    styleManager.restoreGuardianCheckpoint(restoreCandidate)
                }
                self.restoreCandidate = nil
            }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                restoreCandidate = nil
            }
        } message: {
            Text(EagleLocalization.text(
                en: "Eagle saves how everything is now, checks every stored file, and then restores.",
                es: "Eagle guarda cómo está todo ahora, comprueba cada archivo guardado y luego restaura."
            ))
        }
        .confirmationDialog(
            EagleLocalization.text(en: "Delete recovery point?", es: "¿Eliminar punto de recuperación?"),
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(EagleLocalization.text(en: "Delete", es: "Eliminar"), role: .destructive) {
                if let deleteCandidate { guardian.delete(deleteCandidate) }
                self.deleteCandidate = nil
            }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                deleteCandidate = nil
            }
        }
        .alert(
            EagleLocalization.text(en: "Recovery point unavailable", es: "Punto de recuperación no disponible"),
            isPresented: Binding(
                get: { loadError != nil },
                set: { if !$0 { loadError = nil } }
            )
        ) {
            Button(EagleLocalization.text(en: "OK", es: "Aceptar")) { loadError = nil }
        } message: {
            Text(loadError ?? "")
        }
        .modifier(EagleAppliedStyleNotice(tellsWhatIsPending: true))
        .overlay {
            if styleManager.isWorking {
                EagleBlockingProgress(
                    title: styleManager.stage,
                    progress: styleManager.progress
                )
            }
        }
    }

    /// What went wrong, said before anything else.
    private func issueCard(_ title: String, _ issue: String, retry: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.orange)
            Text(issue).font(.subheadline).foregroundStyle(.secondary)
            if let retry {
                Button(EagleLocalization.text(en: "Retry", es: "Reintentar"), action: retry)
                    .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .eagleSystemSurface(colorScheme)
    }

    private func pendingCard(_ reference: EagleGuardianPendingReference) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(EagleLocalization.text(en: "Interrupted change detected", es: "Se detectó un cambio interrumpido"))
                .font(.headline)
                .foregroundStyle(.orange)

            Text(EagleLocalization.text(
                en: "Eagle found a protected state from an operation that did not finish. You can recover it or discard it after checking your phone.",
                es: "Eagle encontró un estado protegido de una operación que no terminó. Puedes recuperarlo o descartarlo después de revisar tu iPhone."
            ))
            .font(.subheadline)
            .foregroundStyle(.secondary)

            HStack {
                if verifyingID == reference.url.path {
                    ProgressView()
                    Button(EagleLocalization.text(en: "Cancel", es: "Cancelar")) {
                        cancelVerification()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button(EagleLocalization.text(en: "Recover", es: "Recuperar")) {
                        verifyForConfirmation(.pending(reference))
                    }
                    .buttonStyle(.borderedProminent)
                    .eagleProminentLabel()
                    .disabled(styleManager.isWorking || verificationToken != nil)
                }
                Button(EagleLocalization.text(en: "Discard", es: "Descartar"), role: .destructive) {
                    discardPending(reference)
                }
                .buttonStyle(.bordered)
                .disabled(styleManager.isWorking || verificationToken != nil)
            }
        }
        .padding(18)
        .eagleSystemSurface(colorScheme)
    }

    private func checkpointRow(_ checkpoint: EagleGuardianCheckpointReference) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(checkpoint.title).font(.headline)
                Spacer(minLength: 8)
                Text(checkpoint.createdAt, format: .dateTime.day().month().year())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(checkpoint.componentTitles)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack {
                if verifyingID == checkpoint.id {
                    ProgressView()
                    Button(EagleLocalization.text(en: "Cancel", es: "Cancelar")) {
                        cancelVerification()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button(EagleLocalization.text(en: "Restore", es: "Restaurar")) {
                        verifyForConfirmation(.archive(checkpoint))
                    }
                    .buttonStyle(.bordered)
                    .disabled(styleManager.isWorking || verificationToken != nil)
                }
                Spacer(minLength: 8)
                Button(EagleLocalization.text(en: "Delete", es: "Eliminar"), role: .destructive) {
                    deleteCandidate = checkpoint
                }
                .buttonStyle(.borderless)
                .disabled(styleManager.isWorking || verificationToken != nil)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.top, 8)
        }
        .padding(18)
    }

    /// The little there is to know, and only what applies to this iPhone.
    private var guardianRules: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !guardian.checkpoints.isEmpty {
                Text(EagleLocalization.text(
                    en: "Eagle checks every point before it restores it. A damaged one is never used.",
                    es: "Eagle comprueba cada punto antes de restaurarlo. Uno dañado no se usa nunca."
                ))
            }
            if guardian.additionalCheckpointCount > 0 {
                Text(EagleLocalization.text(
                    en: "\(guardian.additionalCheckpointCount) additional file(s) remain on disk. Remove visible points or review the files to reach them.",
                    es: "\(guardian.additionalCheckpointCount) archivo(s) adicionales permanecen en el disco. Elimina puntos visibles o revisa los archivos para acceder a ellos."
                ))
            }
            if guardian.checkpoints.reduce(Int64(0), { $0 + max(0, $1.fileByteCount) }) >= 2 * 1_024 * 1_024 * 1_024 {
                Text(EagleLocalization.text(
                    en: "Visible recovery files total over 2 GB. Review saved points if storage is low.",
                    es: "Los archivos de recuperación visibles suman más de 2 GB. Revisa los puntos guardados si queda poco espacio."
                ))
                .foregroundStyle(.orange)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
    }

    private func verifyForConfirmation(_ source: EagleGuardianRestoreSource) {
        guard verificationToken == nil, !styleManager.isWorking else { return }
        let token = UUID()
        verificationToken = token
        verifyingID = source.id
        verificationTask = Task {
            defer {
                if verificationToken == token {
                    verificationToken = nil
                    verifyingID = nil
                    verificationTask = nil
                }
            }
            do {
                _ = try await EagleGuardianIO.shared.verify(source)
                try Task.checkCancellation()
                guard verificationToken == token else { return }
                guard EagleGuardianRecoveryCodec.matchesSource(source) else {
                    throw EagleGuardianError.unreadable
                }
                restoreCandidate = source
            } catch is CancellationError {
                // Cancellation is a UI decision; every recovery file stays on disk.
            } catch {
                guard !Task.isCancelled, verificationToken == token else { return }
                loadError = error.localizedDescription
                guardian.refresh()
            }
        }
    }

    private func discardPending(_ reference: EagleGuardianPendingReference) {
        guard verificationToken == nil, !styleManager.isWorking else { return }
        let token = UUID()
        verificationToken = token
        verifyingID = reference.url.path
        verificationTask = Task {
            defer {
                if verificationToken == token {
                    verificationToken = nil
                    verifyingID = nil
                    verificationTask = nil
                }
            }
            do {
                let preflight = try await EagleGuardianIO.shared.verifyDiscardPending(reference)
                try Task.checkCancellation()
                guard verificationToken == token else { return }
                try guardian.discardPendingRecovery(reference, preflight: preflight)
            } catch is CancellationError {
                // Cancellation leaves the Pending file available for recovery.
            } catch {
                guard !Task.isCancelled, verificationToken == token else { return }
                loadError = error.localizedDescription
                guardian.refresh()
            }
        }
    }

    private func cancelVerification() {
        verificationTask?.cancel()
        verificationTask = nil
        verificationToken = nil
        verifyingID = nil
    }
}

/// Full-screen "working" card while Eagle applies something. Visual only: it shows the same title and
/// progress it is given. Eagle's rainbow activity mark, a monochrome bar (like Prepare's) that glides
/// to each new value, the percentage rolling, and a soft entrance and exit wherever it is shown.
struct EagleBlockingProgress: View {
    let title: String
    let progress: Double

    @Environment(\.colorScheme) private var colorScheme

    private var clamped: Double { max(0, min(progress, 1)) }
    private var percent: Int { Int(clamped * 100) }

    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 14) {
                EagleRainbowSpinner(size: 26)
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule()
                            .fill(Color.primary)
                            .frame(width: max(6, geometry.size.width * clamped))
                    }
                }
                .frame(width: 200, height: 6)
                .animation(.spring(response: 0.55, dampingFraction: 0.9), value: clamped)
                Text("\(percent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: percent)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.14), radius: 24, y: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue("\(percent)%")
        }
        // Carries its own animation, so it eases in and out even where it is shown without one.
        .transition(.eagleWorking)
    }
}
