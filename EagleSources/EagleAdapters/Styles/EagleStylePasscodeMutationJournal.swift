import CryptoKit
import Darwin
import Foundation

/// Records that Styles has attempted to change Passcode images. This is an
/// operation receipt, not evidence that any image came from the iOS factory.
nonisolated struct EagleStylePasscodeMutationJournal {
    nonisolated struct Entry: Codable, Equatable {
        let path: String
        let byteCount: Int
        let sha256: String
    }

    nonisolated enum State: Equatable {
        case absent
        case active
        case released([Entry])
    }

    private struct Record: Codable, Equatable {
        let version: Int
        let status: String
        let entries: [Entry]
    }

    static let shared = Self(directory: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
    )[0].appendingPathComponent("EagleCompleteStyles", isDirectory: true))

    private static let name = "PasscodeMutationState.json"
    private static let maximumRecordBytes = 2 * 1024 * 1024
    private static let maximumEntries = 4_096
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func load() throws -> State {
        let directoryFD = openDirectory(allowMissing: true)
        if directoryFD == -2 { return .absent }
        guard directoryFD >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { _ = Darwin.close(directoryFD) }
        try verifyDirectory(directoryFD)

        let descriptor = Self.name.withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        if descriptor < 0 {
            if errno == ENOENT { return .absent }
            throw CocoaError(.fileReadUnknown)
        }
        defer { _ = Darwin.close(descriptor) }
        var initial = stat()
        guard Darwin.fstat(descriptor, &initial) == 0,
              initial.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              initial.st_nlink == 1,
              initial.st_size > 0,
              initial.st_size <= Self.maximumRecordBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let length = Int(initial.st_size)
        var bytes = Data(count: length)
        let complete = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let start = buffer.baseAddress else { return false }
            var offset = 0
            while offset < length {
                let count = Darwin.read(descriptor, start.advanced(by: offset), length - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if count == 0 { return false }
                offset += count
            }
            return true
        }
        guard complete else { throw CocoaError(.fileReadCorruptFile) }
        var extra: UInt8 = 0
        var extraCount = Darwin.read(descriptor, &extra, 1)
        while extraCount < 0 && errno == EINTR {
            extraCount = Darwin.read(descriptor, &extra, 1)
        }
        var final = stat()
        guard extraCount == 0,
              Darwin.fstat(descriptor, &final) == 0,
              final.st_dev == initial.st_dev,
              final.st_ino == initial.st_ino,
              final.st_size == initial.st_size,
              final.st_mtimespec.tv_sec == initial.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec == initial.st_mtimespec.tv_nsec else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var named = stat()
        guard Self.name.withCString({
            Darwin.fstatat(directoryFD, $0, &named, AT_SYMLINK_NOFOLLOW)
        }) == 0,
              named.st_dev == initial.st_dev,
              named.st_ino == initial.st_ino else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try verifyDirectory(directoryFD)
        let record = try JSONDecoder().decode(Record.self, from: bytes)
        guard record.version == 1,
              record.entries.count <= Self.maximumEntries,
              Set(record.entries.map(\.path)).count == record.entries.count,
              record.entries.allSatisfy({
                  $0.path.hasPrefix("/") && $0.path.utf8.count <= 1_024 &&
                  $0.byteCount > 0 && $0.byteCount <= 8 * 1024 * 1024 &&
                  $0.sha256.utf8.count == 64 &&
                  $0.sha256.utf8.allSatisfy {
                      (48...57).contains($0) || (97...102).contains($0)
                  }
              }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        switch record.status {
        case "active":
            return .active
        case "released" where !record.entries.isEmpty:
            return .released(record.entries)
        default:
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func markActive() throws {
        // A corrupted receipt cannot be overwritten to manufacture absence.
        if case .active = try load() { return }
        try publish(Record(version: 1, status: "active", entries: []))
    }

    func validateReleasePayload(originals: [CompleteStyleFileSnapshot]) throws -> [Entry] {
        try releaseRecord(originals: originals).entries
    }

    func markReleased(entries: [Entry]) throws {
        guard case .active = try load() else {
            throw CocoaError(.fileWriteUnknown)
        }
        let record = Record(version: 1, status: "released", entries: entries)
        try validateRecord(record)
        try publish(record)
    }

    func markReleased(originals: [CompleteStyleFileSnapshot]) throws {
        try markReleased(entries: validateReleasePayload(originals: originals))
    }

    private func releaseRecord(originals: [CompleteStyleFileSnapshot]) throws -> Record {
        guard !originals.isEmpty, originals.count <= Self.maximumEntries else {
            throw CocoaError(.fileWriteUnknown)
        }
        let entries = originals.map { file in
            Entry(
                path: file.path,
                byteCount: file.data.count,
                sha256: SHA256.hash(data: file.data)
                    .map { String(format: "%02x", $0) }.joined()
            )
        }
        guard Set(entries.map(\.path)).count == entries.count,
              entries.allSatisfy({
                  $0.path.hasPrefix("/") && $0.path.utf8.count <= 1_024 &&
                  $0.byteCount > 0 && $0.byteCount <= 8 * 1024 * 1024
              }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let record = Record(version: 1, status: "released", entries: entries)
        try validateRecord(record)
        return record
    }

    private func validateRecord(_ record: Record) throws {
        guard !record.entries.isEmpty,
              record.entries.count <= Self.maximumEntries,
              Set(record.entries.map(\.path)).count == record.entries.count,
              record.entries.allSatisfy({
                  $0.path.hasPrefix("/") && $0.path.utf8.count <= 1_024 &&
                  $0.byteCount > 0 && $0.byteCount <= 8 * 1024 * 1024 &&
                  $0.sha256.utf8.count == 64
              }),
              try JSONEncoder().encode(record).count <= Self.maximumRecordBytes else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func matchesReleased(
        _ entries: [Entry],
        read: (String, Int) -> Data?
    ) -> Bool {
        !entries.isEmpty && entries.allSatisfy { entry in
            guard let current = read(entry.path, entry.byteCount),
                  current.count == entry.byteCount else { return false }
            let digest = SHA256.hash(data: current)
                .map { String(format: "%02x", $0) }.joined()
            return digest == entry.sha256
        }
    }

    private func publish(_ record: Record) throws {
        let encoded = try JSONEncoder().encode(record)
        guard !encoded.isEmpty, encoded.count <= Self.maximumRecordBytes else {
            throw CocoaError(.fileWriteUnknown)
        }
        let directoryFD = openDirectory(allowMissing: false)
        guard directoryFD >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { _ = Darwin.close(directoryFD) }
        try verifyDirectory(directoryFD)

        let temporary = ".PasscodeMutationState-" + UUID().uuidString + ".tmp"
        let descriptor = temporary.withCString {
            Darwin.openat(
                directoryFD, $0,
                O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                mode_t(0o600)
            )
        }
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer {
            _ = temporary.withCString { Darwin.unlinkat(directoryFD, $0, 0) }
        }
        var writeFailed = false
        encoded.withUnsafeBytes { buffer in
            guard let start = buffer.baseAddress else {
                writeFailed = true
                return
            }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(
                    descriptor, start.advanced(by: offset), buffer.count - offset
                )
                if count < 0 {
                    if errno == EINTR { continue }
                    writeFailed = true
                    break
                }
                if count == 0 {
                    writeFailed = true
                    break
                }
                offset += count
            }
        }
        let synced = !writeFailed && Darwin.fsync(descriptor) == 0
        let closed = Darwin.close(descriptor) == 0
        guard synced && closed else { throw CocoaError(.fileWriteUnknown) }

        // The private directory is serialized by Eagle's Passcode operation
        // gate. Rename publishes the complete record; directory fsync must
        // finish before a system digit writer is allowed to run.
        try verifyDirectory(directoryFD)
        let renamed = temporary.withCString { temp in
            Self.name.withCString { name in
                Darwin.renameat(directoryFD, temp, directoryFD, name)
            }
        }
        guard renamed == 0, Darwin.fsync(directoryFD) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard try load() == (record.status == "active"
            ? .active : .released(record.entries)) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func openDirectory(allowMissing: Bool) -> Int32 {
        let descriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        if descriptor < 0 && allowMissing && errno == ENOENT { return -2 }
        return descriptor
    }

    private func verifyDirectory(_ descriptor: Int32) throws {
        var opened = stat()
        var named = stat()
        guard Darwin.fstat(descriptor, &opened) == 0,
              Darwin.lstat(directory.path, &named) == 0,
              opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              named.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              opened.st_dev == named.st_dev,
              opened.st_ino == named.st_ino else {
            throw CocoaError(.fileReadUnknown)
        }
    }
}
