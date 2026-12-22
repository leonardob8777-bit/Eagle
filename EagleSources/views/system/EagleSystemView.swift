import CryptoKit
import Combine
import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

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
                en: "Verification failed. Guardian blocked the restore before changing any file.",
                es: "La verificación falló. Guardian bloqueó la restauración antes de cambiar archivos."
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
            en: "The latest Guardian point could not be saved. Undo remains available.",
            es: "No se pudo guardar el último punto de Guardian. Deshacer sigue disponible."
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

    func protectLiveChange(named title: String) async throws {
        let styleManager = CompleteStyleManager.shared
        var snapshot = CompleteStyleUndoSnapshot(
            createdAt: Date(),
            previousActiveName: styleManager.activeStyleName,
            previousActivePackID: styleManager.activePackID,
            previousVisualPackID: styleManager.activeVisualPackID,
            passcodeFiles: [],
            cardFile: nil,
            installedWallpaperPaths: [],
            changedComponents: ["homeScreen"]
        )
        snapshot.transactionID = UUID()
        snapshot.displayName = title
        snapshot.previousDockCapacity = EagleStoredThemeValues.dockUndoCapacity()
        snapshot.previousIconThemeNames = IconThemeManager.shared.selectedThemeNames
        snapshot.previousIconShape = IconThemeManager.shared.selectedIconShape.rawValue
        snapshot.changedLiveConfiguration = true
        try CompleteStyleUndoStore.shared.begin(snapshot)
        try await CompleteStyleUndoStore.shared.commit(snapshot)
        styleManager.refreshUndoAvailability()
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

// MARK: - Scenes

extension EagleSceneAuraMode {
    var localizedName: String {
        switch self {
        case .glow: return EagleLocalization.text(en: "Glow", es: "Brillo")
        case .pulse: return EagleLocalization.text(en: "Pulse", es: "Pulso")
        case .eagle: return EagleLocalization.text(en: "Eagle", es: "Eagle")
        case .tint: return EagleLocalization.text(en: "Tint", es: "Color")
        case .rainbow: return EagleLocalization.text(en: "Rainbow", es: "Arcoíris")
        }
    }
}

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

    var systemImage: String {
        switch self {
        case .pending: return "clock.fill"
        case .applied: return "checkmark.circle.fill"
        case .skipped: return "minus.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .pending: return .blue
        case .applied: return .green
        case .skipped: return .secondary
        case .failed: return .orange
        }
    }
}

struct EagleScene: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var symbol: String
    var packID: String
    var wallpaperPackID: String? = nil
    var passcodePackID: String? = nil
    var cardPackID: String? = nil
    var wallpaper: Bool
    var passcode: Bool
    var card: Bool
    var dockCapacity: Int?
    var iconThemeNames: [String]
    var iconShapeRaw: String?
    var islandAura: EagleSceneAuraProfile? = nil
    var dockAura: EagleSceneAuraProfile? = nil
    var isBuiltIn: Bool
    let createdAt: Date

    var pack: CompleteStylePack? {
        CompleteStylePack.all.first { $0.id == packID }
    }

    var wallpaperPack: CompleteStylePack? {
        CompleteStylePack.all.first { $0.id == (wallpaperPackID ?? packID) }
    }

    var passcodePack: CompleteStylePack? {
        CompleteStylePack.all.first { $0.id == (passcodePackID ?? packID) }
    }

    var cardPack: CompleteStylePack? {
        CompleteStylePack.all.first { $0.id == (cardPackID ?? packID) }
    }

    var isFusion: Bool {
        let identifiers = Set([
            wallpaper ? wallpaperPack?.id : nil,
            passcode ? passcodePack?.id : nil,
            card ? cardPack?.id : nil
        ].compactMap { $0 })
        return identifiers.count > 1
    }

    var localizedName: String {
        guard isBuiltIn else { return name }
        switch name {
        case "Focus": return EagleLocalization.text(en: "Focus", es: "Enfoque")
        case "Night": return EagleLocalization.text(en: "Night", es: "Noche")
        case "Play": return EagleLocalization.text(en: "Play", es: "Juego")
        case "Calm": return EagleLocalization.text(en: "Calm", es: "Calma")
        default: return name
        }
    }

    var selectedPartCount: Int {
        [wallpaper, passcode, card].filter { $0 }.count
    }

    var requestedComponents: [EagleSceneComponent] {
        var components: [EagleSceneComponent] = []
        if wallpaper { components.append(.wallpaper) }
        if passcode { components.append(.passcode) }
        if card { components.append(.card) }
        if dockCapacity != nil { components.append(.dockLayout) }
        if !iconThemeNames.isEmpty || iconShapeRaw != nil { components.append(.icons) }
        if islandAura != nil { components.append(.islandAura) }
        if dockAura != nil { components.append(.dockAura) }
        return components
    }

    var summary: String {
        var parts: [String] = []
        if isFusion { parts.append("Fusion") }
        if wallpaper {
            parts.append(isFusion
                ? EagleLocalization.text(
                    en: "Wallpaper \(wallpaperPack?.localizedName ?? "—")",
                    es: "Fondo \(wallpaperPack?.localizedName ?? "—")"
                )
                : EagleLocalization.text(en: "Wallpaper", es: "Fondo"))
        }
        if passcode {
            parts.append(isFusion
                ? EagleLocalization.text(
                    en: "Passcode \(passcodePack?.localizedName ?? "—")",
                    es: "Código \(passcodePack?.localizedName ?? "—")"
                )
                : EagleLocalization.text(en: "Passcode", es: "Código"))
        }
        if card {
            parts.append(isFusion
                ? EagleLocalization.text(
                    en: "Card \(cardPack?.localizedName ?? "—")",
                    es: "Tarjeta \(cardPack?.localizedName ?? "—")"
                )
                : EagleLocalization.text(en: "Card", es: "Tarjeta"))
        }
        if let dockCapacity { parts.append("Dock \(dockCapacity)") }
        if !iconThemeNames.isEmpty || iconShapeRaw != nil {
            parts.append(EagleLocalization.text(en: "Icons", es: "Iconos"))
        }
        if let islandAura {
            parts.append("Island \(islandAura.mode.localizedName)")
        }
        if let dockAura {
            parts.append("Dock Aura \(dockAura.mode.localizedName)")
        }
        return parts.joined(separator: " · ")
    }

    func importedCopy() -> EagleScene {
        EagleScene(
            id: UUID(),
            name: localizedName,
            symbol: symbol,
            packID: packID,
            wallpaperPackID: wallpaperPackID,
            passcodePackID: passcodePackID,
            cardPackID: cardPackID,
            wallpaper: wallpaper,
            passcode: passcode,
            card: card,
            dockCapacity: dockCapacity,
            iconThemeNames: iconThemeNames,
            iconShapeRaw: iconShapeRaw,
            islandAura: islandAura,
            dockAura: dockAura,
            isBuiltIn: false,
            createdAt: Date()
        )
    }

    static let builtIns: [EagleScene] = [
        EagleScene(
            id: UUID(uuidString: "EAF10000-0000-4000-8000-000000000001")!,
            name: "Focus",
            symbol: "scope",
            packID: "terminal",
            wallpaper: true,
            passcode: true,
            card: true,
            dockCapacity: 4,
            iconThemeNames: [],
            iconShapeRaw: nil,
            isBuiltIn: true,
            createdAt: Date(timeIntervalSince1970: 1)
        ),
        EagleScene(
            id: UUID(uuidString: "EAF10000-0000-4000-8000-000000000002")!,
            name: "Night",
            symbol: "moon.stars.fill",
            packID: "obsidian",
            wallpaper: true,
            passcode: true,
            card: true,
            dockCapacity: 5,
            iconThemeNames: [],
            iconShapeRaw: nil,
            isBuiltIn: true,
            createdAt: Date(timeIntervalSince1970: 2)
        ),
        EagleScene(
            id: UUID(uuidString: "EAF10000-0000-4000-8000-000000000003")!,
            name: "Play",
            symbol: "gamecontroller.fill",
            packID: "arcade",
            wallpaper: true,
            passcode: true,
            card: true,
            dockCapacity: 6,
            iconThemeNames: [],
            iconShapeRaw: nil,
            isBuiltIn: true,
            createdAt: Date(timeIntervalSince1970: 3)
        ),
        EagleScene(
            id: UUID(uuidString: "EAF10000-0000-4000-8000-000000000004")!,
            name: "Calm",
            symbol: "wind",
            packID: "brisa",
            wallpaper: true,
            passcode: true,
            card: true,
            dockCapacity: 5,
            iconThemeNames: [],
            iconShapeRaw: nil,
            isBuiltIn: true,
            createdAt: Date(timeIntervalSince1970: 4)
        )
    ]
}

struct EagleMomentSuggestion {
    let scene: EagleScene
    let headline: String
    let reason: String
    let factors: [String]
    let accent: Color
}

enum EagleMomentEngine {
    static func suggestion(at date: Date = Date()) -> EagleMomentSuggestion {
        let calendar = Calendar.autoupdatingCurrent
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)
        let weekend = weekday == 1 || weekday == 7
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        if lowPower {
            return build(
                name: EagleLocalization.text(en: "Essential", es: "Esencial"),
                symbol: "battery.25percent",
                wallpaper: "terminal",
                passcode: "terminal",
                card: "obsidian",
                dock: 4,
                headline: EagleLocalization.text(en: "Less noise, less energy", es: "Menos ruido, menos energía"),
                reason: EagleLocalization.text(
                    en: "Low Power Mode is active, so Moment favors a dark, focused combination and a compact Dock.",
                    es: "El modo de bajo consumo está activo, así que Moment prioriza una combinación oscura y un Dock compacto."
                ),
                factors: [
                    EagleLocalization.text(en: "Low Power", es: "Bajo consumo"),
                    EagleLocalization.text(en: "Dark palette", es: "Paleta oscura"),
                    "Dock 4"
                ],
                accent: .green
            )
        }

        if hour >= 21 || hour < 6 {
            return build(
                name: EagleLocalization.text(en: "After Dark", es: "Trasnoche"),
                symbol: "moon.stars.fill",
                wallpaper: "obsidian",
                passcode: "neon",
                card: "obsidian",
                dock: 5,
                headline: EagleLocalization.text(en: "Color without nighttime glare", es: "Color sin brillo nocturno"),
                reason: EagleLocalization.text(
                    en: "It is late, so Moment keeps the wallpaper and Wallet dark while giving the passcode a controlled neon accent.",
                    es: "Es tarde, así que Moment mantiene oscuros el fondo y Wallet, con un acento neón controlado en el código."
                ),
                factors: [
                    EagleLocalization.text(en: "Night", es: "Noche"),
                    EagleLocalization.text(en: "High contrast", es: "Alto contraste"),
                    "Dock 5"
                ],
                accent: .indigo
            )
        }

        if weekend && hour >= 10 && hour < 21 {
            return build(
                name: EagleLocalization.text(en: "Weekend Energy", es: "Energía de fin de semana"),
                symbol: "sparkles",
                wallpaper: "arcade",
                passcode: "neon",
                card: "aero",
                dock: 6,
                headline: EagleLocalization.text(en: "A brighter, playful mix", es: "Una mezcla más viva y divertida"),
                reason: EagleLocalization.text(
                    en: "It is daytime on the weekend, so Moment opens the palette and gives the Dock maximum useful space.",
                    es: "Es de día durante el fin de semana, así que Moment abre la paleta y da al Dock el máximo espacio útil."
                ),
                factors: [
                    EagleLocalization.text(en: "Weekend", es: "Fin de semana"),
                    EagleLocalization.text(en: "Daylight", es: "Luz de día"),
                    "Dock 6"
                ],
                accent: .orange
            )
        }

        if !weekend && hour >= 7 && hour < 18 {
            return build(
                name: EagleLocalization.text(en: "Deep Work", es: "Concentración"),
                symbol: "scope",
                wallpaper: "terminal",
                passcode: "terminal",
                card: "obsidian",
                dock: 4,
                headline: EagleLocalization.text(en: "Useful information, fewer distractions", es: "Información útil, menos distracciones"),
                reason: EagleLocalization.text(
                    en: "It is a weekday work period, so Moment chooses a precise palette and the standard Dock layout.",
                    es: "Es un período de trabajo entre semana, así que Moment elige una paleta precisa y el Dock estándar."
                ),
                factors: [
                    EagleLocalization.text(en: "Weekday", es: "Entre semana"),
                    EagleLocalization.text(en: "Focus", es: "Enfoque"),
                    "Dock 4"
                ],
                accent: .green
            )
        }

        return build(
            name: EagleLocalization.text(en: "Reset", es: "Reinicio"),
            symbol: "wind",
            wallpaper: "brisa",
            passcode: "aero",
            card: "brisa",
            dock: 5,
            headline: EagleLocalization.text(en: "A calmer transition", es: "Una transición más tranquila"),
            reason: EagleLocalization.text(
                en: "This is a transition period, so Moment uses a balanced blue palette with comfortable Dock spacing.",
                es: "Es un período de transición, así que Moment usa una paleta azul equilibrada y un Dock cómodo."
            ),
            factors: [
                EagleLocalization.text(en: "Balanced", es: "Equilibrado"),
                EagleLocalization.text(en: "Calm palette", es: "Paleta tranquila"),
                "Dock 5"
            ],
            accent: .cyan
        )
    }

    private static func build(
        name: String,
        symbol: String,
        wallpaper: String,
        passcode: String,
        card: String,
        dock: Int,
        headline: String,
        reason: String,
        factors: [String],
        accent: Color
    ) -> EagleMomentSuggestion {
        let stableID = UUID(uuidString: "EAF20000-0000-4000-8000-000000000001")!
        let scene = EagleScene(
            id: stableID,
            name: name,
            symbol: symbol,
            packID: wallpaper,
            wallpaperPackID: wallpaper,
            passcodePackID: passcode,
            cardPackID: card,
            wallpaper: true,
            passcode: true,
            card: true,
            dockCapacity: dock,
            iconThemeNames: [],
            iconShapeRaw: nil,
            isBuiltIn: false,
            createdAt: Date()
        )
        return EagleMomentSuggestion(
            scene: scene,
            headline: headline,
            reason: reason,
            factors: factors,
            accent: accent
        )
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
        let validDockCapacity = EagleStoredThemeValues.sceneDockCapacity(
            dockCapacity, extendedMayBeActive: extendedDockMayBeActive
        )
        let requestedShape = iconShapeRaw.flatMap(EagleIconShape.init(rawValue:))
        let extendedDockBlockedDetail = EagleLocalization.text(
            en: "An extended Dock capacity may be active. Apply a standard Dock capacity in Dock before changing it with a Scene or Style.",
            es: "Puede haber una capacidad ampliada del Dock activa. Aplica una capacidad estándar en Dock antes de cambiarla con una Scene o un Estilo."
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

        let shouldApplyDock = validDockCapacity != nil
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
                        en: "None of the Scene's icon themes are installed.",
                        es: "Ninguno de los temas de iconos de la Scene está instalado."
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

    /// Compatibility adapter for Complete Styles while Scenes consumes the
    /// structured component results directly.
    func apply(
        dockCapacity: Int?,
        iconThemeNames: [String]?,
        iconShapeRaw: String?,
        applyIcons: Bool
    ) async -> String {
        let results = await applyForScene(
            dockCapacity: dockCapacity,
            iconThemeNames: iconThemeNames,
            iconShapeRaw: iconShapeRaw,
            applyIcons: applyIcons
        )
        return results.map {
            "\($0.component.localizedName): \($0.state.localizedName) — \($0.detail)"
        }.joined(separator: ". ")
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

/// Scenes contain names and selected component identifiers, never artwork.
/// Read the exact bounded regular file and retain damaged entries for review.
nonisolated enum EagleSceneRecordFile {
    static let maximumBytes = 16 * 1024 * 1024

    struct Stamp: Equatable {
        let device: UInt64
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int64
        let modifiedNanoseconds: Int64
        let changedSeconds: Int64
        let changedNanoseconds: Int64

        init?(_ info: stat) {
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1,
                  info.st_size > 0,
                  info.st_size <= EagleSceneRecordFile.maximumBytes else { return nil }
            device = UInt64(info.st_dev)
            inode = UInt64(info.st_ino)
            size = Int64(info.st_size)
            modifiedSeconds = Int64(info.st_mtimespec.tv_sec)
            modifiedNanoseconds = Int64(info.st_mtimespec.tv_nsec)
            changedSeconds = Int64(info.st_ctimespec.tv_sec)
            changedNanoseconds = Int64(info.st_ctimespec.tv_nsec)
        }
    }

    struct Record {
        let data: Data
        let stamp: Stamp
    }

    static func read(at url: URL, afterOpening: () -> Void = {}) throws -> Data? {
        try readRecord(at: url, afterOpening: afterOpening)?.data
    }

    static func readRecord(at url: URL, afterOpening: () -> Void = {}) throws -> Record? {
        let parent = url.deletingLastPathComponent()
        let directory = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { _ = Darwin.close(directory) }
        var parentBefore = stat()
        var parentNamed = stat()
        guard Darwin.fstat(directory, &parentBefore) == 0,
              Darwin.lstat(parent.path, &parentNamed) == 0,
              parentNamed.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              parentNamed.st_dev == parentBefore.st_dev,
              parentNamed.st_ino == parentBefore.st_ino else {
            throw CocoaError(.fileReadUnknown)
        }
        let descriptor = url.lastPathComponent.withCString {
            Darwin.openat(directory, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        if descriptor < 0 {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadUnknown)
        }
        defer { _ = Darwin.close(descriptor) }

        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              let openedStamp = Stamp(before) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        afterOpening()
        let expected = Int(before.st_size)
        var data = Data()
        data.reserveCapacity(expected)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < expected {
            let remaining = min(buffer.count, expected - data.count)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, remaining)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw CocoaError(.fileReadUnknown)
            }
            guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
            data.append(contentsOf: buffer.prefix(count))
        }
        var extra: UInt8 = 0
        var extraCount: Int
        repeat { extraCount = Darwin.read(descriptor, &extra, 1) }
            while extraCount < 0 && errno == EINTR
        var after = stat()
        var named = stat()
        var parentAfter = stat()
        guard extraCount == 0,
              Darwin.fstat(descriptor, &after) == 0,
              Darwin.fstatat(directory, url.lastPathComponent, &named, AT_SYMLINK_NOFOLLOW) == 0,
              Darwin.lstat(parent.path, &parentAfter) == 0,
              Stamp(after) == openedStamp,
              Stamp(named) == openedStamp,
              parentAfter.st_dev == parentBefore.st_dev,
              parentAfter.st_ino == parentBefore.st_ino else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return Record(data: data, stamp: openedStamp)
    }

    static func write(_ data: Data, to url: URL, expected: Stamp? = nil) throws -> Stamp {
        guard !data.isEmpty, data.count <= maximumBytes else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let parent = url.deletingLastPathComponent()
        var parentInfo = stat()
        guard Darwin.lstat(parent.path, &parentInfo) == 0,
              parentInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var existing = stat()
        let currentStamp: Stamp?
        if Darwin.lstat(url.path, &existing) == 0 {
            guard let stamp = Stamp(existing) else { throw CocoaError(.fileWriteUnknown) }
            currentStamp = stamp
        } else if errno != ENOENT {
            throw CocoaError(.fileWriteUnknown)
        } else {
            currentStamp = nil
        }
        guard currentStamp == expected else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
        guard let written = try readRecord(at: url), written.data == data else {
            throw CocoaError(.fileWriteUnknown)
        }
        return written.stamp
    }

    static func removeIfPresent(at url: URL, expected: Stamp?) throws {
        let parent = url.deletingLastPathComponent()
        let directory = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { _ = Darwin.close(directory) }
        var existing = stat()
        let found = Darwin.fstatat(directory, url.lastPathComponent, &existing, AT_SYMLINK_NOFOLLOW)
        if found != 0 {
            if errno == ENOENT, expected == nil { return }
            throw CocoaError(.fileWriteUnknown)
        }
        guard let stamp = Stamp(existing), stamp == expected,
              Darwin.unlinkat(directory, url.lastPathComponent, 0) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        var remaining = stat()
        guard Darwin.fstatat(directory, url.lastPathComponent, &remaining, AT_SYMLINK_NOFOLLOW) != 0,
              errno == ENOENT else { throw CocoaError(.fileWriteUnknown) }
    }
}

@MainActor
final class EagleSceneManager: ObservableObject {
    static let shared = EagleSceneManager()

    @Published private(set) var customScenes: [EagleScene] = []
    @Published private(set) var activeSceneID: UUID?
    @Published private(set) var activeTransientScene: EagleScene?
    @Published private(set) var isApplying = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastRun: EagleSceneRunReport?
    @Published private(set) var pendingScene: EagleScene?
    @Published private(set) var storageIssue: String?
    @Published var notice: EagleNotice?

    private let fm = FileManager.default
    private let fileURL: URL
    private let lastRunURL: URL
    private let pendingSceneURL: URL
    private let activeKey = "eagle.scenes.active"
    private var libraryBlocked = false
    private var historyBlocked = false
    private var pendingBlocked = false
    private var libraryStamp: EagleSceneRecordFile.Stamp?
    private var historyStamp: EagleSceneRecordFile.Stamp?
    private var pendingStamp: EagleSceneRecordFile.Stamp?

    private init() {
        let directory = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Eagle", isDirectory: true)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("Scenes.plist")
        lastRunURL = directory.appendingPathComponent("LastSceneRun.plist")
        pendingSceneURL = directory.appendingPathComponent("PendingScene.plist")
        reloadStorage()
        if let raw = UserDefaults.standard.string(forKey: activeKey) {
            activeSceneID = UUID(uuidString: raw)
        }
    }

    func reloadStorage() {
        var issues: [String] = []
        do {
            let record = try EagleSceneRecordFile.readRecord(at: fileURL)
            let scenes = try record.map { try PropertyListDecoder().decode([EagleScene].self, from: $0.data) }
            customScenes = (scenes ?? []).filter { !$0.isBuiltIn }
            libraryStamp = record?.stamp
            libraryBlocked = false
        } catch {
            libraryStamp = nil
            libraryBlocked = true
            issues.append(EagleLocalization.text(en: "saved Scenes", es: "Scenes guardadas"))
        }
        do {
            let record = try EagleSceneRecordFile.readRecord(at: lastRunURL)
            lastRun = try record.map { try PropertyListDecoder().decode(EagleSceneRunReport.self, from: $0.data) }
            historyStamp = record?.stamp
            historyBlocked = false
        } catch {
            historyStamp = nil
            historyBlocked = true
            issues.append(EagleLocalization.text(en: "Scene history", es: "historial de Scenes"))
        }
        do {
            let record = try EagleSceneRecordFile.readRecord(at: pendingSceneURL)
            pendingScene = try record.map { try PropertyListDecoder().decode(EagleScene.self, from: $0.data) }
            pendingStamp = record?.stamp
            pendingBlocked = false
        } catch {
            pendingStamp = nil
            pendingBlocked = true
            issues.append(EagleLocalization.text(en: "pending Scene", es: "Scene pendiente"))
        }
        storageIssue = issues.isEmpty ? nil : EagleLocalization.text(
            en: "Eagle kept unreadable Scene data. Retry after reviewing the saved files.",
            es: "Eagle conservó los datos de Scenes que no pudo leer. Reintenta después de revisar los archivos guardados."
        ) + " " + issues.joined(separator: ", ") + "."
    }

    var allScenes: [EagleScene] { EagleScene.builtIns + customScenes }

    var activeScene: EagleScene? {
        allScenes.first { $0.id == activeSceneID }
            ?? (activeTransientScene?.id == activeSceneID ? activeTransientScene : nil)
    }

    var hasPendingShortcut: Bool {
        guard EagleFeaturePolicy.allows(.scenes) else { return false }
        return UserDefaults.standard.string(forKey: EagleSceneShortcutBridge.pendingSceneKey) != nil ||
            UserDefaults.standard.bool(forKey: EagleSceneShortcutBridge.pendingMomentKey)
    }

    var hasPendingPreparation: Bool {
        pendingScene != nil && !pendingBlocked
    }

    @discardableResult
    func save(_ scene: EagleScene) -> Bool {
        var value = scene
        value.isBuiltIn = false
        var next = customScenes
        if let index = next.firstIndex(where: { $0.id == value.id }) {
            next[index] = value
        } else {
            next.append(value)
        }
        guard persistScenes(next) else { return false }
        customScenes = next
        return true
    }

    @discardableResult
    func delete(_ scene: EagleScene) -> Bool {
        guard !scene.isBuiltIn else { return false }
        let next = customScenes.filter { $0.id != scene.id }
        guard persistScenes(next) else { return false }
        customScenes = next
        if activeSceneID == scene.id {
            activeSceneID = nil
            UserDefaults.standard.removeObject(forKey: activeKey)
        }
        return true
    }

    func applyPendingShortcutIfNeeded() {
        guard !isApplying else { return }
        guard !pendingBlocked else {
            reportStorageFailure(EagleLocalization.text(
                en: "Review the saved pending Scene before starting another Scene.",
                es: "Revisa la Scene pendiente guardada antes de iniciar otra Scene."
            ))
            return
        }
        guard EagleFeaturePolicy.allows(.scenes) else {
            let hadPendingShortcut = UserDefaults.standard.string(
                forKey: EagleSceneShortcutBridge.pendingSceneKey
            ) != nil || UserDefaults.standard.bool(
                forKey: EagleSceneShortcutBridge.pendingMomentKey
            )
            guard hadPendingShortcut else { return }
            UserDefaults.standard.removeObject(forKey: EagleSceneShortcutBridge.pendingSceneKey)
            UserDefaults.standard.removeObject(forKey: EagleSceneShortcutBridge.pendingMomentKey)
            notice = EagleNotice(EagleLocalization.text(
                en: "Scenes require the Advanced or Laboratory feature channel. Nothing was applied.",
                es: "Escenas requiere el canal Avanzado o Laboratorio. No se aplicó ningún cambio."
            ))
            return
        }
        if pendingScene != nil {
            resumePendingIfReady()
            if isApplying || pendingScene != nil { return }
        }
        let scene: EagleScene
        if UserDefaults.standard.bool(forKey: EagleSceneShortcutBridge.pendingMomentKey) {
            scene = EagleMomentEngine.suggestion().scene
        } else if let raw = UserDefaults.standard.string(
                    forKey: EagleSceneShortcutBridge.pendingSceneKey
                  ),
                  let id = UUID(uuidString: raw),
                  let saved = allScenes.first(where: { $0.id == id }) {
            scene = saved
        } else {
            return
        }
        UserDefaults.standard.removeObject(forKey: EagleSceneShortcutBridge.pendingSceneKey)
        UserDefaults.standard.removeObject(forKey: EagleSceneShortcutBridge.pendingMomentKey)
        apply(scene)
    }

    func resumePendingIfReady() {
        guard EagleFeaturePolicy.allows(.scenes) else { return }
        guard let pendingScene, !isApplying else { return }
        guard hasRequiredAccess(for: pendingScene) else { return }
        apply(pendingScene)
    }

    func apply(_ scene: EagleScene) {
        guard EagleFeaturePolicy.allows(.scenes) else {
            notice = EagleNotice(EagleLocalization.text(
                en: "Scenes are unavailable on the Stable channel. Choose Advanced in Compatibility first.",
                es: "Escenas no está disponible en el canal Estable. Elige Avanzado en Compatibilidad primero."
            ))
            return
        }
        guard !isApplying, !CompleteStyleManager.shared.isWorking else { return }
        guard !pendingBlocked else {
            reportStorageFailure(EagleLocalization.text(
                en: "Review the saved pending Scene before starting another Scene.",
                es: "Revisa la Scene pendiente guardada antes de iniciar otra Scene."
            ))
            return
        }
        let wallpaperPack = scene.wallpaper ? scene.wallpaperPack : nil
        let passcodePack = scene.passcode ? scene.passcodePack : nil
        let cardPack = scene.card ? scene.cardPack : nil
        let requestedComponents = scene.requestedComponents
        guard !requestedComponents.isEmpty else {
            notice = EagleNotice(EagleLocalization.text(
                en: "This Scene does not contain any changes.",
                es: "Esta Scene no contiene cambios."
            ))
            return
        }

        guard hasRequiredAccess(for: scene) else {
            if queuePending(scene, components: requestedComponents) {
                notice = EagleNotice(EagleLocalization.text(
                    en: "This Scene is saved as pending. Prepare Eagle once and it will continue in order from the first component.",
                    es: "Esta Scene quedó pendiente. Prepara Eagle una vez y continuará en orden desde el primer componente."
                ))
            }
            return
        }

        let changesLiveConfiguration = scene.dockCapacity != nil ||
            !scene.iconThemeNames.isEmpty || scene.iconShapeRaw != nil
        guard let sceneReservation = EagleGuardianTransactionContext.shared.reserveScene() else {
            return
        }
        // Hold the Scene gate while the recovery point is archived off the UI
        // actor. No live change may start until its Undo commit has returned.
        isApplying = true
        Task {
            defer {
                // An unavailable Style pack or an early Undo failure may leave
                // this marker unconsumed. Never pass it to the next operation.
                _ = EagleGuardianTransactionContext.shared.consumeLiveChange()
                EagleGuardianTransactionContext.shared.releaseScene(sceneReservation)
            }
            if changesLiveConfiguration {
                if scene.selectedPartCount == 0 {
                    do {
                        try await EagleGuardianStore.shared.protectLiveChange(
                            named: scene.localizedName
                        )
                    } catch {
                        notice = EagleNotice(EagleLocalization.text(
                            en: "Guardian could not protect the current Home Screen state, so this Scene was not applied.",
                            es: "Guardian no pudo proteger el estado actual de inicio, así que no aplicó esta Scene."
                        ))
                        isApplying = false
                        return
                    }
                }
            }

            guard clearPendingScene() else {
                isApplying = false
                return
            }
            if changesLiveConfiguration && scene.selectedPartCount > 0 {
                EagleGuardianTransactionContext.shared.markLiveChange()
            }
            progress = 0
            let startedAt = Date()
            lastRun = EagleSceneRunReport(
                id: UUID(), sceneID: scene.id, sceneName: scene.localizedName,
                startedAt: startedAt, finishedAt: nil, results: []
            )
            persistLastRun()

            var results: [EagleSceneComponentResult] = []

            let hasValidStylePart = wallpaperPack != nil || passcodePack != nil || cardPack != nil
            if hasValidStylePart {
                CompleteStyleManager.shared.clearSceneResult(for: sceneReservation)
                CompleteStyleManager.shared.lastResult = nil
                CompleteStyleManager.shared.apply(selection: CompleteStyleSelection(
                    title: scene.localizedName,
                    wallpaperPack: wallpaperPack,
                    passcodePack: passcodePack,
                    cardPack: cardPack
                ), sceneToken: sceneReservation)
                while CompleteStyleManager.shared.isWorking {
                    let styleWeight = Double(scene.selectedPartCount) / Double(requestedComponents.count)
                    progress = max(progress, CompleteStyleManager.shared.progress * styleWeight)
                    try? await Task.sleep(nanoseconds: 180_000_000)
                }
            }

            let liveUndoProtected = scene.selectedPartCount == 0 ||
                CompleteStyleManager.shared.hasConfirmedSceneUndo(for: sceneReservation)
            let completedStyleComponents = hasValidStylePart
                ? (CompleteStyleManager.shared.consumeSceneResult(for: sceneReservation)?.components ?? [])
                : []
            let styleResults = Dictionary(
                uniqueKeysWithValues: completedStyleComponents.map {
                    (sceneComponent(for: $0.component), EagleSceneComponentResult(
                        component: sceneComponent(for: $0.component),
                        state: sceneState(for: $0.state),
                        detail: $0.detail
                    ))
                }
            )
            for component in [EagleSceneComponent.wallpaper, .passcode, .card]
                where requestedComponents.contains(component) {
                if let value = styleResults[component] {
                    results.append(value)
                } else {
                    results.append(.init(
                        component: component,
                        state: .failed,
                        detail: EagleLocalization.text(
                            en: "The referenced Style pack is unavailable; this component was not applied.",
                            es: "El paquete de Estilo referenciado no está disponible; este componente no se aplicó."
                        )
                    ))
                }
                updateProgress(results.count, total: requestedComponents.count)
            }

            if scene.dockCapacity != nil || !scene.iconThemeNames.isEmpty || scene.iconShapeRaw != nil {
                if liveUndoProtected {
                    let liveResults = await EagleLiveConfigurationController.shared.applyForScene(
                        dockCapacity: scene.dockCapacity,
                        iconThemeNames: scene.iconThemeNames,
                        iconShapeRaw: scene.iconShapeRaw,
                        applyIcons: !scene.iconThemeNames.isEmpty || scene.iconShapeRaw != nil
                    )
                    results.append(contentsOf: liveResults)
                } else {
                    let reason = EagleLocalization.text(
                        en: "The Style did not save Undo, so Dock and Icons were not changed.",
                        es: "El Estilo no guardó Deshacer; Dock e Iconos no se cambiaron."
                    )
                    for component in [EagleSceneComponent.dockLayout, .icons]
                        where requestedComponents.contains(component) {
                        results.append(.init(component: component, state: .failed, detail: reason))
                    }
                }
                updateProgress(results.count, total: requestedComponents.count)
            }

            if let islandAura = scene.islandAura {
                results.append(await EagleSceneAuraExecutor.shared.apply(islandAura, to: .island))
                updateProgress(results.count, total: requestedComponents.count)
            }
            if let dockAura = scene.dockAura {
                results.append(await EagleSceneAuraExecutor.shared.apply(dockAura, to: .dock))
                updateProgress(results.count, total: requestedComponents.count)
            }

            let remainsPending = results.contains { $0.state == .pending }
            lastRun = EagleSceneRunReport(
                id: lastRun?.id ?? UUID(),
                sceneID: scene.id,
                sceneName: scene.localizedName,
                startedAt: startedAt,
                finishedAt: remainsPending ? nil : Date(),
                results: results
            )
            let pendingRecordReady = remainsPending
                ? persistPendingScene(scene) : clearPendingScene()
            persistLastRun()

            if lastRun?.hasAppliedChanges == true {
                activeSceneID = scene.id
                activeTransientScene = allScenes.contains(where: { $0.id == scene.id }) ? nil : scene
                UserDefaults.standard.set(scene.id.uuidString, forKey: activeKey)
            }
            progress = 1
            isApplying = false
            let summary = runSummary(for: scene, results: results)
            notice = EagleNotice(pendingRecordReady ? summary : summary + " " + EagleLocalization.text(
                en: "Pending Scene storage needs review before continuing.",
                es: "Debes revisar el almacenamiento de la Scene pendiente antes de continuar."
            ))
            EagleGuardianStore.shared.refresh()
        }
    }

    private func hasRequiredAccess(for scene: EagleScene) -> Bool {
        if scene.selectedPartCount > 0, !EagleAccessManager.shared.sbxready { return false }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let needsProtectedLiveAccess = scene.dockCapacity != nil ||
            !scene.iconThemeNames.isEmpty || scene.iconShapeRaw != nil ||
            auraCanAttempt(scene, component: .islandAura, version: version) ||
            auraCanAttempt(scene, component: .dockAura, version: version)
        if needsProtectedLiveAccess, !EagleAccessManager.shared.dsready { return false }
        return true
    }

    private func auraCanAttempt(
        _ scene: EagleScene,
        component: EagleSceneComponent,
        version: OperatingSystemVersion
    ) -> Bool {
        switch component {
        case .islandAura:
            guard let profile = scene.islandAura else { return false }
            return EagleSpringBoardEffectIdentity.supportsRenderer(
                version, surface: .island,
                modelIdentifier: EagleDynamicIslandCompatibility.current.modelIdentifier
            ) && EagleFeaturePolicy.allowsSceneAura(
                profile.mode, target: .island, operatingSystemVersion: version
            ) && EagleDynamicIslandCompatibility.current.canAttemptLiveIslandAura
        case .dockAura:
            guard let profile = scene.dockAura else { return false }
            return EagleSpringBoardEffectIdentity.supportsRenderer(
                version, surface: .dock, modelIdentifier: devicemachine()
            ) && EagleFeaturePolicy.allowsSceneAura(
                profile.mode, target: .dock, operatingSystemVersion: version
            )
        default:
            return false
        }
    }

    private func queuedResult(
        for component: EagleSceneComponent,
        in scene: EagleScene,
        version: OperatingSystemVersion
    ) -> EagleSceneComponentResult {
        let auraEligibilityDeferred = (component == .islandAura || component == .dockAura) &&
            !auraCanAttempt(scene, component: component, version: version)
        return EagleSceneComponentResult(
            component: component,
            state: .pending,
            detail: auraEligibilityDeferred
                ? EagleLocalization.text(
                    en: "Eagle will recheck Aura eligibility when this Scene continues; nothing has been sent.",
                    es: "Eagle volverá a comprobar si Aura está disponible cuando continúe esta Scene; no se ha enviado nada."
                )
                : EagleLocalization.text(
                    en: "Waiting for one explicit Prepare attempt.",
                    es: "Esperando un intento explícito de Preparar."
                )
        )
    }

    private func queuePending(_ scene: EagleScene, components: [EagleSceneComponent]) -> Bool {
        guard persistPendingScene(scene) else { return false }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        lastRun = EagleSceneRunReport(
            id: UUID(),
            sceneID: scene.id,
            sceneName: scene.localizedName,
            startedAt: Date(),
            finishedAt: nil,
            results: components.map { queuedResult(for: $0, in: scene, version: version) }
        )
        persistLastRun()
        return true
    }

    private func persistPendingScene(_ scene: EagleScene) -> Bool {
        guard !pendingBlocked else {
            reportStorageFailure(EagleLocalization.text(
                en: "Review the saved pending Scene before starting another Scene.",
                es: "Revisa la Scene pendiente guardada antes de iniciar otra Scene."
            ))
            return false
        }
        do {
            let data = try PropertyListEncoder().encode(scene)
            pendingStamp = try EagleSceneRecordFile.write(data, to: pendingSceneURL, expected: pendingStamp)
            pendingScene = scene
            return true
        } catch {
            pendingBlocked = true
            reportStorageFailure(EagleLocalization.text(
                en: "The pending Scene could not be verified on disk. Eagle kept its file for review.",
                es: "No se pudo verificar la Scene pendiente en el disco. Eagle conservó el archivo para revisión."
            ))
            return false
        }
    }

    private func clearPendingScene() -> Bool {
        guard !pendingBlocked else { return false }
        do {
            try EagleSceneRecordFile.removeIfPresent(at: pendingSceneURL, expected: pendingStamp)
            pendingStamp = nil
            pendingScene = nil
            return true
        } catch {
            pendingBlocked = true
            reportStorageFailure(EagleLocalization.text(
                en: "The pending Scene could not be cleared. Eagle kept it for review.",
                es: "No se pudo borrar la Scene pendiente. Eagle la conservó para revisión."
            ))
            return false
        }
    }

    private func persistLastRun() {
        guard let lastRun, !historyBlocked else { return }
        do {
            let data = try PropertyListEncoder().encode(lastRun)
            historyStamp = try EagleSceneRecordFile.write(data, to: lastRunURL, expected: historyStamp)
        } catch {
            historyBlocked = true
            reportStorageFailure(EagleLocalization.text(
                en: "Scene history could not be verified on disk. Eagle kept the file for review.",
                es: "No se pudo verificar el historial de Scenes en el disco. Eagle conservó el archivo para revisión."
            ))
        }
    }

    private func sceneComponent(for component: CompleteStyleComponent) -> EagleSceneComponent {
        switch component {
        case .wallpaper: return .wallpaper
        case .passcode: return .passcode
        case .card: return .card
        }
    }

    private func sceneState(for state: CompleteStyleResultState) -> EagleSceneResultState {
        switch state {
        case .applied: return .applied
        case .skipped: return .skipped
        case .failed: return .failed
        }
    }

    private func updateProgress(_ completed: Int, total: Int) {
        progress = Double(min(completed, total)) / Double(max(total, 1))
    }

    private func runSummary(
        for scene: EagleScene,
        results: [EagleSceneComponentResult]
    ) -> String {
        let applied = results.filter { $0.state == .applied }.count
        let skipped = results.filter { $0.state == .skipped }.count
        let failed = results.filter { $0.state == .failed }.count
        let pending = results.filter { $0.state == .pending }.count
        return EagleLocalization.text(
            en: "\(scene.localizedName): \(applied) applied, \(skipped) skipped, \(failed) failed, \(pending) pending. Review the component report below.",
            es: "\(scene.localizedName): \(applied) aplicado(s), \(skipped) omitido(s), \(failed) fallido(s), \(pending) pendiente(s). Revisa el informe por componente."
        )
    }

    private func persistScenes(_ scenes: [EagleScene]) -> Bool {
        guard !libraryBlocked else {
            reportStorageFailure(EagleLocalization.text(
                en: "Saved Scenes need review before changes can be saved.",
                es: "Revisa las Scenes guardadas antes de guardar cambios."
            ))
            return false
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do {
            let data = try encoder.encode(scenes)
            libraryStamp = try EagleSceneRecordFile.write(data, to: fileURL, expected: libraryStamp)
            return true
        } catch {
            libraryBlocked = true
            reportStorageFailure(EagleLocalization.text(
                en: "Saved Scenes could not be verified on disk. Eagle kept the previous view; review the file and retry.",
                es: "No se pudieron verificar las Scenes guardadas en el disco. Eagle conservó la vista anterior; revisa el archivo y reintenta."
            ))
            return false
        }
    }

    private func reportStorageFailure(_ message: String) {
        storageIssue = message
        notice = EagleNotice(message)
    }
}

struct EagleNotice: Identifiable {
    let id = UUID()
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

// MARK: - Capsules

enum EagleCapsuleError: LocalizedError {
    case tooLarge
    case unreadable
    case wrongType
    case integrity
    case invalidScene

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return EagleLocalization.text(en: "This Capsule is larger than the safe limit.", es: "Esta Capsule supera el límite seguro.")
        case .unreadable:
            return EagleLocalization.text(en: "This file is not a readable Eagle Capsule.", es: "Este archivo no es una Eagle Capsule legible.")
        case .wrongType:
            return EagleLocalization.text(en: "This Capsule type or version is not supported.", es: "Este tipo o versión de Capsule no es compatible.")
        case .integrity:
            return EagleLocalization.text(en: "The Capsule checksum does not match. Import was blocked.", es: "El checksum de la Capsule no coincide. Se bloqueó la importación.")
        case .invalidScene:
            return EagleLocalization.text(en: "The Capsule contains an invalid Scene recipe.", es: "La Capsule contiene una receta de Scene no válida.")
        }
    }
}

private struct EagleCapsulePayload: Codable {
    let formatVersion: Int
    let capsuleID: UUID
    let name: String
    let creator: String
    let createdAt: Date
    let scene: EagleScene
}

private struct EagleCapsuleEnvelope: Codable {
    let type: String
    let formatVersion: Int
    let payload: Data
    let checksum: String
}

enum EagleCapsuleCodec {
    static let maximumSize = 512 * 1024

    static func encode(_ scene: EagleScene) throws -> Data {
        let payload = EagleCapsulePayload(
            formatVersion: 1,
            capsuleID: UUID(),
            name: scene.localizedName,
            creator: "Eagle",
            createdAt: Date(),
            scene: scene
        )
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payloadData = try encoder.encode(payload)
        let envelope = EagleCapsuleEnvelope(
            type: "com.eagle.scene",
            formatVersion: 1,
            payload: payloadData,
            checksum: EagleIntegrity.digest(payloadData)
        )
        let data = try encoder.encode(envelope)
        guard data.count <= maximumSize else { throw EagleCapsuleError.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> EagleScene {
        guard data.count <= maximumSize else { throw EagleCapsuleError.tooLarge }
        guard let envelope = try? PropertyListDecoder().decode(EagleCapsuleEnvelope.self, from: data) else {
            throw EagleCapsuleError.unreadable
        }
        guard envelope.type == "com.eagle.scene", envelope.formatVersion == 1 else {
            throw EagleCapsuleError.wrongType
        }
        guard EagleIntegrity.digest(envelope.payload) == envelope.checksum else {
            throw EagleCapsuleError.integrity
        }
        guard let payload = try? PropertyListDecoder().decode(EagleCapsulePayload.self, from: envelope.payload),
              payload.formatVersion == 1 else {
            throw EagleCapsuleError.unreadable
        }
        let scene = payload.scene
        let availablePackIDs = Set(CompleteStylePack.all.map(\.id))
        let referencedPackIDs = [
            scene.packID,
            scene.wallpaperPackID,
            scene.passcodePackID,
            scene.cardPackID
        ].compactMap { $0 }
        guard scene.name.count <= 40,
              !scene.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              referencedPackIDs.allSatisfy({ availablePackIDs.contains($0) }),
              scene.dockCapacity.map({ (4...6).contains($0) }) ?? true,
              scene.iconThemeNames.count <= 8,
              scene.iconThemeNames.allSatisfy({ $0.count <= 80 && !$0.contains("/") && !$0.contains("\\") }),
              scene.iconShapeRaw.map({ EagleIconShape(rawValue: $0) != nil }) ?? true,
              scene.dockAura?.mode != .tint else {
            throw EagleCapsuleError.invalidScene
        }
        return scene.importedCopy()
    }
}

extension UTType {
    static let eagleCapsule = UTType(
        exportedAs: "com.leonardobaptiste.eagle.scene-capsule",
        conformingTo: .data
    )
}

struct EagleCapsuleDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.eagleCapsule, .data] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw EagleCapsuleError.unreadable
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - System hub

struct EagleSystemView: View {
    @ObservedObject private var guardian = EagleGuardianStore.shared
    @ObservedObject private var scenes = EagleSceneManager.shared
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scenesAllowed: Bool {
        EagleFeaturePolicy.allows(
            .scenes,
            channel: EagleFeaturePolicy.channel(from: channelRaw)
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                systemHero

                NavigationLink(destination: EagleGuardianView()) {
                    systemRow(
                        title: "Guardian",
                        subtitle: guardian.checkpoints.isEmpty
                            ? EagleLocalization.text(en: "Verified recovery begins with your next change", es: "La recuperación verificada comienza con tu próximo cambio")
                            : EagleLocalization.text(en: "\(guardian.checkpoints.count) verified recovery points", es: "\(guardian.checkpoints.count) puntos de recuperación verificados"),
                        symbol: "checkmark.shield.fill",
                        color: .green
                    )
                }

                if scenesAllowed {
                    NavigationLink(destination: EagleScenesView()) {
                        systemRow(
                            title: EagleLocalization.text(en: "Scenes", es: "Escenas"),
                            subtitle: scenes.activeScene.map {
                                EagleLocalization.text(en: "\($0.localizedName) is active", es: "\($0.localizedName) está activa")
                            } ?? EagleLocalization.text(en: "Change the whole mood in one action", es: "Cambia todo el ambiente en una acción"),
                            symbol: "rectangle.3.group.fill",
                            color: .indigo
                        )
                    }

                    NavigationLink(destination: EagleCapsulesView()) {
                        systemRow(
                            title: "Capsules",
                            subtitle: EagleLocalization.text(en: "Share safe, checksum-verified Scenes", es: "Comparte Escenas seguras y verificadas"),
                            symbol: "shippingbox.fill",
                            color: .orange
                        )
                    }
                } else {
                    NavigationLink(destination: EagleCompatibilityCenterView()) {
                        systemRow(
                            title: EagleLocalization.text(en: "Scenes require Advanced", es: "Escenas requiere Avanzado"),
                            subtitle: EagleLocalization.text(
                                en: "Open Compatibility to choose the Advanced channel",
                                es: "Abre Compatibilidad para elegir el canal Avanzado"
                            ),
                            symbol: "lock.shield.fill",
                            color: .secondary
                        )
                    }
                    .accessibilityHint(EagleLocalization.text(
                        en: "Opens feature channel settings",
                        es: "Abre los ajustes del canal de funciones"
                    ))
                }

                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "lock.doc.fill")
                        .foregroundStyle(.blue)
                    Text(EagleLocalization.text(
                        en: scenesAllowed
                            ? "One engine connects all three: every Scene uses Guardian, and every Capsule can contain only a validated Scene recipe."
                            : "Guardian remains available on Stable. Scenes and Capsules appear only when the Advanced or Laboratory channel is selected.",
                        es: scenesAllowed
                            ? "Un solo motor conecta las tres: cada Escena usa Guardian y cada Capsule solo puede contener una receta validada."
                            : "Guardian permanece disponible en Estable. Escenas y Capsules aparecen solo al elegir Avanzado o Laboratorio."
                    ))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(20)
        }
        .eagleScreenBackdrop()
        .navigationTitle("Eagle System")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guardian.refresh()
        }
    }

    private var systemHero: some View {
        let pendingPresent: Bool = {
            if case .present = guardian.pendingStatus { return true }
            return false
        }()
        let needsAttention = guardian.invalidCheckpointCount > 0 ||
            guardian.pendingStatus.errorMessage != nil || pendingPresent ||
            guardian.lastArchiveIssue != nil
        let checkingPending: Bool = {
            if case .checking = guardian.pendingStatus { return true }
            return false
        }()
        let hasDeferredPending: Bool = {
            if case .present(let reference) = guardian.pendingStatus {
                return reference.fileStamp.byteCount >
                    EagleGuardianRecoveryCodec.maximumEagerPendingBytes
            }
            return false
        }()
        let hasDeferred = hasDeferredPending || guardian.checkpoints.contains { !$0.verifiedAtRefresh }
        let fullyChecked = !needsAttention && !checkingPending && !hasDeferred
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                ZStack {
                    Circle().fill(.white.opacity(0.18))
                    Image(systemName: "bird.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 52, height: 52)
                Spacer()
                Label(
                    fullyChecked
                        ? EagleLocalization.text(en: "Verified", es: "Verificado")
                        : hasDeferred && !needsAttention && !checkingPending
                            ? EagleLocalization.text(en: "Available", es: "Disponible")
                            : EagleLocalization.text(en: "Review", es: "Revisar"),
                    systemImage: fullyChecked ? "checkmark.seal.fill"
                        : hasDeferred && !needsAttention && !checkingPending
                            ? "shield.lefthalf.filled" : "exclamationmark.triangle.fill"
                )
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(EagleLocalization.text(en: "One tap. One safe way back.", es: "Un toque. Una forma segura de volver."))
                    .font(.title2.bold())
                Text(EagleLocalization.text(
                    en: "Scenes for speed, Guardian for confidence, Capsules for sharing.",
                    es: "Scenes para velocidad, Guardian para confianza y Capsules para compartir."
                ))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.09, green: 0.18, blue: 0.42), .indigo, Color(red: 0.36, green: 0.18, blue: 0.65)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                heroSheen
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    // A soft light that drifts slowly across the hero so the header feels alive;
    // it holds still when Reduce Motion is on.
    private var heroSheen: some View {
        EagleAmbientTimeline(paused: reduceMotion) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let a = reduceMotion
                ? 0.6
                : (seconds / 9).truncatingRemainder(dividingBy: 1) * 2 * Double.pi

            Circle()
                .fill(Color.white.opacity(0.13))
                .frame(width: 190, height: 190)
                .blur(radius: 55)
                .offset(x: CGFloat(cos(a)) * 120, y: CGFloat(sin(a)) * 44)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
    }

    private func systemRow(title: String, subtitle: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 46, height: 46)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(.primary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.05), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.05), radius: 6, y: 3)
    }
}

// MARK: - Guardian UI

struct EagleGuardianView: View {
    @ObservedObject private var guardian = EagleGuardianStore.shared
    @ObservedObject private var styleManager = CompleteStyleManager.shared
    @State private var restoreCandidate: EagleGuardianRestoreSource?
    @State private var deleteCandidate: EagleGuardianCheckpointReference?
    @State private var loadError: String?
    @State private var verificationTask: Task<Void, Never>?
    @State private var verificationToken: UUID?
    @State private var verifyingID: String?

    var body: some View {
        let pendingIssue = guardian.pendingStatus.errorMessage
        let pendingPresent: Bool = {
            if case .present = guardian.pendingStatus { return true }
            return false
        }()
        ScrollView {
            VStack(spacing: 18) {
                guardianHero(pendingIssue: pendingIssue, pendingPresent: pendingPresent)

                if let issue = guardian.lastArchiveIssue {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(EagleLocalization.text(en: "Guardian point unavailable", es: "Punto de Guardian no disponible"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text(issue).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                }

                if let issue = pendingIssue {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(EagleLocalization.text(en: "Action needed", es: "Requiere atención"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text(issue).font(.subheadline).foregroundStyle(.secondary)
                        Button(EagleLocalization.text(en: "Retry", es: "Reintentar")) {
                            guardian.refreshPending(retryImport: true)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                } else if case .present(let reference) = guardian.pendingStatus {
                    pendingCard(reference)
                } else if case .checking = guardian.pendingStatus {
                    ProgressView(EagleLocalization.text(en: "Checking…", es: "Comprobando…"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if guardian.checkpoints.isEmpty {
                    emptyTimeline
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(EagleLocalization.text(en: "Recovery timeline", es: "Línea de recuperación"))
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, alignment: .leading)

                        ForEach(guardian.checkpoints) { checkpoint in
                            checkpointRow(checkpoint)
                        }
                    }
                }

                guardianRules
            }
            .padding(20)
        }
        .eagleScreenBackdrop()
        .navigationTitle("Guardian")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { guardian.refresh() }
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
                en: "Guardian will create a new recovery point first, verify every stored file, and then restore.",
                es: "Guardian creará primero un punto nuevo, verificará cada archivo guardado y luego restaurará."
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
        .eagleNotice(item: $styleManager.lastResult, title: "Eagle Styles") { $0.message }
        .overlay {
            if styleManager.isWorking {
                EagleBlockingProgress(
                    title: styleManager.stage,
                    progress: styleManager.progress
                )
            }
        }
    }

    private func guardianHero(pendingIssue: String?, pendingPresent: Bool) -> some View {
        let needsAttention = guardian.invalidCheckpointCount > 0 ||
            pendingIssue != nil || pendingPresent || guardian.lastArchiveIssue != nil
        let checkingPending: Bool = {
            if case .checking = guardian.pendingStatus { return true }
            return false
        }()
        let visibleArchiveBytes = guardian.checkpoints.reduce(Int64(0)) {
            $0 + max(0, $1.fileByteCount)
        }
        let hasDeferredPending: Bool = {
            if case .present(let reference) = guardian.pendingStatus {
                return reference.fileStamp.byteCount >
                    EagleGuardianRecoveryCodec.maximumEagerPendingBytes
            }
            return false
        }()
        let hasDeferred = hasDeferredPending || guardian.checkpoints.contains { !$0.verifiedAtRefresh }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Image(systemName: needsAttention
                      ? "exclamationmark.shield.fill"
                      : checkingPending || hasDeferred
                        ? "shield.lefthalf.filled" : "checkmark.shield.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(needsAttention ? .orange : checkingPending || hasDeferred
                                     ? .blue : .green)
                Spacer()
                Text(pendingIssue != nil || guardian.lastArchiveIssue != nil ||
                     guardian.invalidCheckpointCount > 0
                     ? "BLOCKED" : pendingPresent
                     ? EagleLocalization.text(en: "Review", es: "Revisar").uppercased()
                     : checkingPending
                     ? EagleLocalization.text(en: "Checking…", es: "Comprobando…")
                     : hasDeferred
                     ? EagleLocalization.text(en: "On restore", es: "Al restaurar")
                     : "SHA-256")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(.primary.opacity(0.06), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(guardian.statusTitle(hasPendingIssue: pendingIssue != nil || pendingPresent))
                    .font(.title2.bold())
                Text(pendingIssue ?? guardian.lastArchiveIssue ?? (pendingPresent
                     ? EagleLocalization.text(
                        en: "An interrupted change needs your decision below.",
                        es: "Un cambio interrumpido necesita tu decisión más abajo."
                     ) : checkingPending
                     ? EagleLocalization.text(en: "Checking…", es: "Comprobando…")
                     : !needsAttention
                     ? EagleLocalization.text(
                        en: "Eagle verifies every recovery point before restoring it. Large points load only when selected.",
                        es: "Eagle verifica cada punto antes de restaurarlo. Los puntos grandes se cargan solo al elegirlos."
                     )
                     : EagleLocalization.text(
                        en: "\(guardian.invalidCheckpointCount) unreadable point(s) remain on disk for review.",
                        es: "\(guardian.invalidCheckpointCount) punto(s) ilegibles permanecen en el disco para revisión."
                     )))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                guardianMetric(value: "\(guardian.checkpoints.count)", label: EagleLocalization.text(en: "Points", es: "Puntos"))
                guardianMetric(value: "12", label: EagleLocalization.text(en: "Visible limit", es: "Límite visible"))
                guardianMetric(
                    value: "\(guardian.checkpoints.filter(\.verifiedAtRefresh).count)",
                    label: EagleLocalization.text(en: "Verified now", es: "Verificados ahora")
                )
            }
            if guardian.additionalCheckpointCount > 0 {
                Text(EagleLocalization.text(
                    en: "\(guardian.additionalCheckpointCount) additional file(s) remain on disk. Remove visible points or review the files to reach them.",
                    es: "\(guardian.additionalCheckpointCount) archivo(s) adicionales permanecen en el disco. Elimina puntos visibles o revisa los archivos para acceder a ellos."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if visibleArchiveBytes >= 2 * 1_024 * 1_024 * 1_024 {
                Text(EagleLocalization.text(
                    en: "Visible recovery files total over 2 GB. Review saved points if storage is low.",
                    es: "Los archivos de recuperación visibles suman más de 2 GB. Revisa los puntos guardados si queda poco espacio."
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func guardianMetric(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func pendingCard(_ reference: EagleGuardianPendingReference) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                EagleLocalization.text(en: "Interrupted change detected", es: "Se detectó un cambio interrumpido"),
                systemImage: "bolt.shield.fill"
            )
            .font(.headline)
            .foregroundStyle(.orange)

            Text(EagleLocalization.text(
                en: "Eagle found a protected state from an operation that did not finish. You can recover it or discard it after checking your phone.",
                es: "Eagle encontró un estado protegido de una operación que no terminó. Puedes recuperarlo o descartarlo después de revisar tu iPhone."
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if reference.fileStamp.byteCount >
                EagleGuardianRecoveryCodec.maximumEagerPendingBytes {
                Label(
                    EagleLocalization.text(en: "Verify on recover", es: "Verificar al recuperar"),
                    systemImage: "shield.lefthalf.filled"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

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
        .padding(17)
        .background(Color.orange.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var emptyTimeline: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(EagleLocalization.text(en: "Your timeline starts automatically", es: "Tu línea comienza automáticamente"))
                .font(.headline)
            Text(EagleLocalization.text(
                en: "Apply a Style or Scene. Eagle will protect the files it is about to touch—there is no backup button to remember.",
                es: "Aplica un Estilo o Scene. Eagle protegerá los archivos que va a tocar; no hay un botón de respaldo que recordar."
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func checkpointRow(_ checkpoint: EagleGuardianCheckpointReference) -> some View {
        HStack(alignment: .top, spacing: 13) {
            VStack(spacing: 0) {
                Circle()
                    .fill(.green)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(.green.opacity(0.22), lineWidth: 6))
                Rectangle()
                    .fill(.primary.opacity(0.08))
                    .frame(width: 2, height: 62)
            }
            .padding(.top, 7)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(checkpoint.title).font(.headline).lineLimit(1)
                    Spacer()
                    Text(checkpoint.createdAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(checkpoint.componentTitles)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    if let count = checkpoint.manifestCount {
                        Label("\(count)", systemImage: "doc.fill")
                    }
                    Label(ByteCountFormatter.string(
                        fromByteCount: checkpoint.verifiedByteCount ?? checkpoint.fileByteCount,
                        countStyle: .file
                    ), systemImage: "externaldrive.fill")
                    Label(checkpoint.verifiedAtRefresh
                          ? EagleLocalization.text(en: "Verified", es: "Verificado")
                          : EagleLocalization.text(en: "Verify on restore", es: "Verificar al restaurar"),
                          systemImage: checkpoint.verifiedAtRefresh ? "checkmark.seal.fill" : "shield.lefthalf.filled")
                        .foregroundStyle(checkpoint.verifiedAtRefresh ? .green : .orange)
                }
                .font(.caption2)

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

                    Spacer()
                    Button(role: .destructive) {
                        deleteCandidate = checkpoint
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .disabled(styleManager.isWorking || verificationToken != nil)
                }
            }
            .padding(15)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
    }

    private var guardianRules: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(EagleLocalization.text(en: "Guardian rules", es: "Reglas de Guardian"), systemImage: "lock.fill")
                .font(.headline)
            Text(EagleLocalization.text(
                en: "• A new restore never starts until the current files are protected.\n• A damaged checksum is blocked, not ignored.\n• Only Eagle-owned wallpaper additions are removed.\n• Up to 12 points appear here; other files remain on disk.",
                es: "• Una restauración no comienza hasta proteger los archivos actuales.\n• Un checksum dañado se bloquea, no se ignora.\n• Solo se retiran fondos agregados por Eagle.\n• Aquí aparecen hasta 12 puntos; los demás archivos permanecen en el disco."
            ))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.green.opacity(0.075))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

// MARK: - Scenes UI

struct EagleScenesView: View {
    @ObservedObject private var manager = EagleSceneManager.shared
    @State private var showingEditor = false
    @State private var previewScene: EagleScene?
    @State private var moment = EagleMomentEngine.suggestion()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                sceneHero

                if let issue = manager.storageIssue {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(EagleLocalization.text(en: "Scene data needs review", es: "Revisa los datos de Scenes"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                        Text(issue).font(.subheadline)
                        Button(EagleLocalization.text(en: "Retry", es: "Reintentar")) {
                            manager.reloadStorage()
                        }
                        .buttonStyle(.bordered)
                    }
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                }

                if manager.hasPendingPreparation {
                    EagleAccessView(compact: true) {
                        manager.resumePendingIfReady()
                    }
                }

                if let report = manager.lastRun {
                    sceneRunReport(report)
                }

                momentCard

                Text(EagleLocalization.text(en: "Ready-made Scenes", es: "Scenes listas"))
                    .font(.title3.bold())

                ForEach(EagleScene.builtIns) { scene in
                    sceneCard(scene)
                }

                HStack {
                    Text(EagleLocalization.text(en: "Your Scenes", es: "Tus Scenes"))
                        .font(.title3.bold())
                    Spacer()
                    Button {
                        showingEditor = true
                    } label: {
                        Label(EagleLocalization.text(en: "New", es: "Nueva"), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }

                if manager.customScenes.isEmpty {
                    Button {
                        showingEditor = true
                    } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "plus.rectangle.on.rectangle")
                                .font(.title)
                            Text(EagleLocalization.text(en: "Create your first Scene", es: "Crea tu primera Scene"))
                                .font(.headline)
                            Text(EagleLocalization.text(
                                en: "Choose one look, the parts you want, and your Dock. Eagle handles the order and recovery.",
                                es: "Elige un estilo, las partes que quieres y tu Dock. Eagle controla el orden y la recuperación."
                            ))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(25)
                        .frame(maxWidth: .infinity)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                    }
                    .buttonStyle(EaglePressableStyle(kind: .card))
                } else {
                    ForEach(manager.customScenes) { scene in
                        sceneCard(scene)
                            .contextMenu {
                                Button(role: .destructive) { manager.delete(scene) } label: {
                                    Label(EagleLocalization.text(en: "Delete Scene", es: "Eliminar Scene"), systemImage: "trash")
                                }
                            }
                    }
                }
            }
            .padding(20)
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Scenes", es: "Escenas"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            moment = EagleMomentEngine.suggestion()
            manager.resumePendingIfReady()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            moment = EagleMomentEngine.suggestion()
        }
        .sheet(isPresented: $showingEditor) {
            EagleSceneEditorView()
        }
        .sheet(item: $previewScene) { scene in
            CompleteStyleLivePreviewView(
                title: scene.localizedName,
                wallpaperPack: scene.wallpaper ? scene.wallpaperPack : nil,
                passcodePack: scene.passcode ? scene.passcodePack : nil,
                cardPack: scene.card ? scene.cardPack : nil
            ) {
                manager.apply(scene)
            }
        }
        .eagleNotice(item: $manager.notice, title: "Scenes") { $0.message }
        .overlay {
            if manager.isApplying {
                EagleBlockingProgress(
                    title: EagleLocalization.text(en: "Applying Scene safely", es: "Aplicando Scene de forma segura"),
                    progress: manager.progress
                )
            }
        }
    }

    private func sceneRunReport(_ report: EagleSceneRunReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    report.isPending
                        ? EagleLocalization.text(en: "Scene pending", es: "Scene pendiente")
                        : EagleLocalization.text(en: "Last Scene result", es: "Último resultado de Scene"),
                    systemImage: report.isPending ? "clock.badge.exclamationmark" : "checklist"
                )
                .font(.headline)
                Spacer()
                Text(report.sceneName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            ForEach(report.results) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.state.systemImage)
                        .foregroundStyle(item.state.color)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(item.component.localizedName)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(item.state.localizedName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(item.state.color)
                        }
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var sceneHero: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: manager.activeScene?.symbol ?? "rectangle.3.group.fill")
                    .font(.title2.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                Spacer()
                Text(manager.activeScene == nil
                     ? EagleLocalization.text(en: "ONE TAP", es: "UN TOQUE")
                     : EagleLocalization.text(en: "ACTIVE", es: "ACTIVA"))
                    .font(.caption.monospaced().bold())
            }
            Text(manager.activeScene?.localizedName ?? EagleLocalization.text(en: "Your phone, by moment", es: "Tu iPhone, según el momento"))
                .font(.title2.bold())
            Text(manager.activeScene?.summary ?? EagleLocalization.text(
                en: "A Scene coordinates Style, Dock, and optional icons as one protected transaction.",
                es: "Una Scene coordina Estilo, Dock e iconos opcionales como una transacción protegida."
            ))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.78))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
    }

    private var momentCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: moment.scene.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(moment.accent)
                    .frame(width: 46, height: 46)
                    .background(moment.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Eagle Moment")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(moment.accent)
                    Text(moment.scene.localizedName)
                        .font(.title3.bold())
                    Text(moment.headline)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "wand.and.stars")
                    .foregroundStyle(moment.accent)
            }

            Text(moment.reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 7) {
                ForEach(moment.factors, id: \.self) { factor in
                    Text(factor)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(moment.accent.opacity(0.09), in: Capsule())
                }
            }

            HStack(spacing: 9) {
                Button {
                    previewScene = moment.scene
                } label: {
                    Label(EagleLocalization.text(en: "Preview", es: "Vista previa"), systemImage: "eye.fill")
                }
                .buttonStyle(.bordered)

                Button {
                    manager.apply(moment.scene)
                } label: {
                    Label(EagleLocalization.text(en: "Use Moment", es: "Usar Moment"), systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .tint(EagleVisualTheme.actionFill)
                .eagleProminentLabel()

                Menu {
                    Button {
                        let saved = moment.scene.importedCopy()
                        if manager.save(saved) {
                            manager.notice = EagleNotice(EagleLocalization.text(
                                en: "\(saved.localizedName) was saved to Your Scenes.",
                                es: "\(saved.localizedName) se guardó en Tus Scenes."
                            ))
                        }
                    } label: {
                        Label(EagleLocalization.text(en: "Save as Scene", es: "Guardar como Scene"), systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)
            }
            .disabled(manager.isApplying)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(moment.accent.opacity(0.18), lineWidth: 1)
        }
    }

    private func sceneCard(_ scene: EagleScene) -> some View {
        let pack = scene.pack
        return HStack(spacing: 14) {
            ZStack {
                LinearGradient(
                    colors: [pack?.primary.color ?? .indigo, pack?.tertiary.color ?? .purple],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: scene.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 54, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(scene.localizedName).font(.headline)
                    if manager.activeSceneID == scene.id {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                Text(scene.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            HStack(spacing: 7) {
                Button {
                    previewScene = scene
                } label: {
                    Image(systemName: "eye.fill")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(EagleLocalization.text(en: "Preview Scene", es: "Vista previa de Scene"))

                Button(EagleLocalization.text(en: "Apply", es: "Aplicar")) {
                    manager.apply(scene)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: manager.isApplying, compact: true))
            }
            .disabled(manager.isApplying)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private enum EagleSceneAuraColorPreset: String, CaseIterable, Identifiable {
    case cyan
    case violet
    case pink
    case amber

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .cyan: return EagleLocalization.text(en: "Electric cyan", es: "Cian eléctrico")
        case .violet: return EagleLocalization.text(en: "Deep violet", es: "Violeta intenso")
        case .pink: return EagleLocalization.text(en: "Neon pink", es: "Rosa neón")
        case .amber: return EagleLocalization.text(en: "Warm amber", es: "Ámbar cálido")
        }
    }

    var color: Color {
        let rgb = components
        return Color(
            red: Double(rgb.red) / 255,
            green: Double(rgb.green) / 255,
            blue: Double(rgb.blue) / 255
        )
    }

    var components: (red: Int, green: Int, blue: Int) {
        switch self {
        case .cyan: return (26, 199, 255)
        case .violet: return (158, 64, 255)
        case .pink: return (255, 54, 174)
        case .amber: return (255, 174, 46)
        }
    }

    func profile(mode: EagleSceneAuraMode) -> EagleSceneAuraProfile {
        let rgb = components
        return EagleSceneAuraProfile(
            mode: mode,
            red: rgb.red,
            green: rgb.green,
            blue: rgb.blue
        )
    }
}

private struct EagleSceneEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var iconManager = IconThemeManager.shared
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @State private var name = ""
    @State private var symbol = "sparkles"
    @State private var packID = CompleteStylePack.all.first?.id ?? "obsidian"
    @State private var fusion = false
    @State private var wallpaperPackID = CompleteStylePack.all.first?.id ?? "obsidian"
    @State private var passcodePackID = CompleteStylePack.all.first?.id ?? "obsidian"
    @State private var cardPackID = CompleteStylePack.all.first?.id ?? "obsidian"
    @State private var wallpaper = true
    @State private var passcode = true
    @State private var card = true
    @State private var dockCapacity = 5
    @State private var includeCurrentIcons = false
    @State private var includeIslandAura = false
    @State private var islandAuraMode = EagleSceneAuraMode.glow
    @State private var islandAuraColor = EagleSceneAuraColorPreset.cyan
    @State private var includeDockAura = false
    @State private var dockAuraMode = EagleSceneAuraMode.glow
    @State private var dockAuraColor = EagleSceneAuraColorPreset.violet
    @State private var saveError: String?

    private var channel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private var islandAuraModes: [EagleSceneAuraMode] {
        EagleSceneAuraMode.allCases.filter {
            $0 != .pulse &&
                EagleFeaturePolicy.allowsSceneAura($0, target: .island, channel: channel)
        }
    }

    private var dockAuraModes: [EagleSceneAuraMode] {
        EagleSceneAuraMode.allCases.filter {
            EagleFeaturePolicy.allowsSceneAura($0, target: .dock, channel: channel)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(EagleLocalization.text(en: "Scene name", es: "Nombre de la Scene"), text: $name)
                        .textInputAutocapitalization(.words)
                    Picker(EagleLocalization.text(en: "Look", es: "Estilo"), selection: $packID) {
                        ForEach(CompleteStylePack.all) { pack in
                            Label(pack.localizedName, systemImage: pack.symbol).tag(pack.id)
                        }
                    }
                } header: {
                    Text(EagleLocalization.text(en: "Identity", es: "Identidad"))
                }

                Section {
                    Toggle(EagleLocalization.text(en: "Wallpaper", es: "Fondo"), isOn: $wallpaper)
                    Toggle(EagleLocalization.text(en: "Passcode", es: "Código"), isOn: $passcode)
                    Toggle(EagleLocalization.text(en: "Wallet card", es: "Tarjeta de Wallet"), isOn: $card)
                } header: {
                    Text(EagleLocalization.text(en: "Style parts", es: "Partes del estilo"))
                } footer: {
                    Text(EagleLocalization.text(
                        en: "Unavailable parts are skipped without stopping compatible ones.",
                        es: "Las partes no disponibles se omiten sin detener las compatibles."
                    ))
                }

                Section {
                    Toggle(
                        EagleLocalization.text(en: "Mix a different Style for each part", es: "Mezclar un Estilo diferente en cada parte"),
                        isOn: $fusion
                    )

                    if fusion {
                        if wallpaper {
                            Picker(EagleLocalization.text(en: "Wallpaper look", es: "Estilo del fondo"), selection: $wallpaperPackID) {
                                ForEach(CompleteStylePack.all) { pack in
                                    Text(pack.localizedName).tag(pack.id)
                                }
                            }
                        }
                        if passcode {
                            Picker(EagleLocalization.text(en: "Passcode look", es: "Estilo del código"), selection: $passcodePackID) {
                                ForEach(CompleteStylePack.all) { pack in
                                    Text(pack.localizedName).tag(pack.id)
                                }
                            }
                        }
                        if card {
                            Picker(EagleLocalization.text(en: "Card look", es: "Estilo de tarjeta"), selection: $cardPackID) {
                                ForEach(CompleteStylePack.all) { pack in
                                    Text(pack.localizedName).tag(pack.id)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Scene Fusion")
                } footer: {
                    Text(fusion
                         ? EagleLocalization.text(
                            en: "Fusion creates one protected Scene from several Eagle Styles.",
                            es: "Fusion crea una Scene protegida desde varios Estilos de Eagle."
                         )
                         : EagleLocalization.text(
                            en: "Optional. Leave this off to keep one consistent look.",
                            es: "Opcional. Déjalo apagado para conservar un solo estilo."
                         ))
                }

                Section {
                    Picker("Dock", selection: $dockCapacity) {
                        Text("4").tag(4)
                        Text("5").tag(5)
                        Text("6").tag(6)
                    }
                    .pickerStyle(.segmented)
                    Toggle(
                        EagleLocalization.text(en: "Include current icon setup", es: "Incluir configuración actual de iconos"),
                        isOn: $includeCurrentIcons
                    )
                    .disabled(iconManager.selectedThemeNames.isEmpty && iconManager.selectedIconShape == .original)
                } header: {
                    Text(EagleLocalization.text(en: "Home Screen", es: "Pantalla de inicio"))
                } footer: {
                    Text(EagleLocalization.text(
                        en: "Eagle stores theme names, never third-party icon files, inside a Scene.",
                        es: "Eagle guarda nombres de temas, nunca archivos de iconos de terceros, dentro de una Scene."
                    ))
                }

                Section {
                    Toggle("Dynamic Island Aura", isOn: $includeIslandAura)
                    if includeIslandAura {
                        Picker(EagleLocalization.text(en: "Island effect", es: "Efecto de Island"), selection: $islandAuraMode) {
                            ForEach(islandAuraModes) { mode in
                                Text(mode.localizedName).tag(mode)
                            }
                        }
                        Picker(EagleLocalization.text(en: "Island color", es: "Color de Island"), selection: $islandAuraColor) {
                            ForEach(EagleSceneAuraColorPreset.allCases) { preset in
                                Label(preset.localizedName, systemImage: "circle.fill")
                                    .foregroundStyle(preset.color)
                                    .tag(preset)
                            }
                        }
                    }

                    Toggle("Dock Aura", isOn: $includeDockAura)
                    if includeDockAura {
                        Picker(EagleLocalization.text(en: "Dock effect", es: "Efecto del Dock"), selection: $dockAuraMode) {
                            ForEach(dockAuraModes) { mode in
                                Text(mode.localizedName).tag(mode)
                            }
                        }
                        Picker(EagleLocalization.text(en: "Dock color", es: "Color del Dock"), selection: $dockAuraColor) {
                            ForEach(EagleSceneAuraColorPreset.allCases) { preset in
                                Label(preset.localizedName, systemImage: "circle.fill")
                                    .foregroundStyle(preset.color)
                                    .tag(preset)
                            }
                        }
                    }
                } header: {
                    Text("Aura profiles")
                } footer: {
                    Text(EagleLocalization.text(
                        en: "Island and Dock keep separate modes and RGB colors. Eagle applies them one at a time and never restarts the iPhone automatically.",
                        es: "Island y Dock conservan modos y colores RGB separados. Eagle los aplica uno por uno y nunca reinicia el iPhone automáticamente."
                    ))
                }
            }
            .onChange(of: fusion) { enabled in
                if enabled {
                    wallpaperPackID = packID
                    passcodePackID = packID
                    cardPackID = packID
                }
            }
            .navigationTitle(EagleLocalization.text(en: "New Scene", es: "Nueva Scene"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(EagleLocalization.text(en: "Cancel", es: "Cancelar")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(EagleLocalization.text(en: "Save", es: "Guardar")) { save() }
                        .disabled(trimmedName.isEmpty || (![wallpaper, passcode, card].contains(true) && dockCapacity == 4 && !includeCurrentIcons))
                }
            }
            .alert(
                EagleLocalization.text(en: "Scene could not be saved", es: "No se pudo guardar la Scene"),
                isPresented: Binding(
                    get: { saveError != nil },
                    set: { if !$0 { saveError = nil } }
                )
            ) {
                Button(EagleLocalization.text(en: "OK", es: "Aceptar")) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    private var trimmedName: String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    private func save() {
        let pack = CompleteStylePack.all.first { $0.id == packID }
        let newScene = EagleScene(
            id: UUID(),
            name: trimmedName,
            symbol: pack?.symbol ?? symbol,
            packID: packID,
            wallpaperPackID: fusion && wallpaper ? wallpaperPackID : nil,
            passcodePackID: fusion && passcode ? passcodePackID : nil,
            cardPackID: fusion && card ? cardPackID : nil,
            wallpaper: wallpaper,
            passcode: passcode,
            card: card,
            dockCapacity: dockCapacity,
            iconThemeNames: includeCurrentIcons ? iconManager.selectedThemeNames : [],
            iconShapeRaw: includeCurrentIcons ? iconManager.selectedIconShape.rawValue : nil,
            islandAura: includeIslandAura ? islandAuraColor.profile(mode: islandAuraMode) : nil,
            dockAura: includeDockAura ? dockAuraColor.profile(mode: dockAuraMode) : nil,
            isBuiltIn: false,
            createdAt: Date()
        )
        if EagleSceneManager.shared.save(newScene) {
            dismiss()
        } else {
            saveError = EagleSceneManager.shared.storageIssue ?? EagleLocalization.text(
                en: "Scene data needs review", es: "Revisa los datos de Scenes"
            )
        }
    }
}

// MARK: - Capsules UI

struct EagleCapsulesView: View {
    @ObservedObject private var scenes = EagleSceneManager.shared
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument: EagleCapsuleDocument?
    @State private var exportFilename = "Eagle-Scene"
    @State private var notice: EagleNotice?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                capsuleHero

                Button {
                    importing = true
                } label: {
                    Label(EagleLocalization.text(en: "Import Eagle Capsule", es: "Importar Eagle Capsule"), systemImage: "square.and.arrow.down.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                }
                .buttonStyle(.borderedProminent)
                // The contrasting colour on the black/white fill, grey while disabled.
                .eagleProminentLabel()

                VStack(alignment: .leading, spacing: 5) {
                    Text(EagleLocalization.text(en: "Share a Scene", es: "Compartir una Scene"))
                        .font(.title3.bold())
                    Text(EagleLocalization.text(
                        en: "The Capsule contains settings only. The recipient chooses when to apply them.",
                        es: "La Capsule solo contiene ajustes. La persona decide cuándo aplicarlos."
                    ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ForEach(scenes.allScenes) { scene in
                    HStack(spacing: 13) {
                        Image(systemName: scene.symbol)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(scene.pack?.secondary.color ?? .indigo)
                            .frame(width: 45, height: 45)
                            .background((scene.pack?.secondary.color ?? .indigo).opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(scene.localizedName).font(.headline)
                            Text(scene.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button {
                            prepareExport(scene)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                capsuleSafety
            }
            .padding(20)
        }
        .eagleScreenBackdrop()
        .navigationTitle("Capsules")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.eagleCapsule, .data],
            allowsMultipleSelection: false
        ) { result in
            importCapsule(result)
        }
        .fileExporter(
            isPresented: $exporting,
            document: exportDocument,
            contentType: .eagleCapsule,
            defaultFilename: exportFilename
        ) { result in
            if case .failure(let error) = result {
                notice = EagleNotice(error.localizedDescription)
            }
            exportDocument = nil
        }
        .eagleNotice(item: $notice, title: "Capsules") { $0.message }
    }

    private var capsuleHero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "shippingbox.and.arrow.backward.fill")
                    .font(.title2)
                    .frame(width: 50, height: 50)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                Spacer()
                Text(".EAGLE")
                    .font(.caption.monospaced().bold())
            }
            Text(EagleLocalization.text(en: "Share the recipe, not the risk.", es: "Comparte la receta, no el riesgo."))
                .font(.title2.bold())
            Text(EagleLocalization.text(
                en: "A Capsule is a tiny, versioned Scene with a SHA-256 checksum. It cannot carry executable code or system paths.",
                es: "Una Capsule es una Scene pequeña y versionada con checksum SHA-256. No puede llevar código ejecutable ni rutas del sistema."
            ))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
    }

    private var capsuleSafety: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(EagleLocalization.text(en: "Import firewall", es: "Firewall de importación"), systemImage: "firewall.fill")
                .font(.headline)
            capsuleRule("512 KB", EagleLocalization.text(en: "Hard size limit", es: "Límite rígido"))
            capsuleRule("SHA-256", EagleLocalization.text(en: "Payload must match", es: "El paquete debe coincidir"))
            capsuleRule("v1", EagleLocalization.text(en: "Known schema only", es: "Solo esquema conocido"))
            capsuleRule("0", EagleLocalization.text(en: "Executable files and paths", es: "Ejecutables y rutas"))
        }
        .padding(17)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func capsuleRule(_ value: String, _ label: String) -> some View {
        HStack {
            Text(value).font(.subheadline.monospaced().bold())
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }

    private func prepareExport(_ scene: EagleScene) {
        do {
            exportDocument = EagleCapsuleDocument(data: try EagleCapsuleCodec.encode(scene))
            let safeName = scene.localizedName
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: "-")
            exportFilename = (safeName.isEmpty ? "Eagle-Scene" : safeName) + ".eagle"
            exporting = true
        } catch {
            notice = EagleNotice(error.localizedDescription)
        }
    }

    private func importCapsule(_ result: Result<[URL], Error>) {
        do {
            let url = try result.get().first
            guard let url else { throw EagleCapsuleError.unreadable }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true else { throw EagleCapsuleError.unreadable }
            guard (values.fileSize ?? 0) <= EagleCapsuleCodec.maximumSize else {
                throw EagleCapsuleError.tooLarge
            }
            // The picker URL may change after its metadata is queried. Read the
            // opened file with the capsule limit before decoding it.
            let data = try EagleBoundedDownloadedData.read(
                at: url, maximumBytes: EagleCapsuleCodec.maximumSize
            )
            let scene = try EagleCapsuleCodec.decode(data)
            guard scenes.save(scene) else {
                notice = EagleNotice(scenes.storageIssue ?? EagleLocalization.text(
                    en: "Scene data needs review", es: "Revisa los datos de Scenes"
                ))
                return
            }
            notice = EagleNotice(EagleLocalization.text(
                en: "\(scene.localizedName) was verified and added to Your Scenes. Nothing was applied automatically.",
                es: "\(scene.localizedName) fue verificada y añadida a Tus Scenes. Nada se aplicó automáticamente."
            ))
        } catch {
            notice = EagleNotice(error.localizedDescription)
        }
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
