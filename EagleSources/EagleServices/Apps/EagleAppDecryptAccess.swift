import Combine
import CryptoKit
import Darwin
import Foundation

/// Ensures the foreground notification and the launch timer resume one attempt once.
struct EagleDecryptResumeGate {
    private(set) var attempt: UUID?

    mutating func begin() -> UUID {
        let value = UUID()
        attempt = value
        return value
    }

    mutating func consume(expected: UUID? = nil) -> Bool {
        guard let active = attempt, expected == nil || expected == active else { return false }
        attempt = nil
        return true
    }
}

/// Owns only Eagle's temporary export names. Finished IPA files are never candidates.
nonisolated enum EagleDecryptTemporaryExport {
    static let sessionID = UUID()

    /// A session lock is held until process exit. Each export uses its own UUID
    /// paths, while another process can test whether their owner is still alive.
    private final class SessionLeases: @unchecked Sendable {
        static let shared = SessionLeases()
        private let lock = NSLock()
        private var descriptors: [String: Int32] = [:]

        func hold(in directory: URL) throws {
            let key = resolvedPath(directory) ?? directory.path
            lock.lock()
            defer { lock.unlock() }
            if descriptors[key] != nil { return }
            let rootFD = key.withCString {
                Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard rootFD >= 0 else { throw posixError() }
            defer { _ = Darwin.close(rootFD) }
            let name = sessionLeaseName(sessionID)
            let pendingName = ".session_pending_\(sessionID.uuidString)-\(UUID().uuidString)"
            let fd = pendingName.withCString {
                Darwin.openat(rootFD, $0,
                              O_CREAT | O_EXCL | O_RDWR | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC,
                              0o600)
            }
            guard fd >= 0 else { throw posixError() }
            var published = false
            defer {
                if !published {
                    _ = Darwin.close(fd)
                    _ = pendingName.withCString { Darwin.unlinkat(rootFD, $0, 0) }
                }
            }
            var info = stat()
            guard fstat(fd, &info) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  info.st_nlink == 1,
                  tryLockLease(fd) else {
                throw posixError()
            }
            let renameResult = pendingName.withCString { from in
                name.withCString { to in
                    Darwin.renameatx_np(rootFD, from, rootFD, to, UInt32(RENAME_EXCL))
                }
            }
            guard renameResult == 0 else { throw posixError() }
            descriptors[key] = fd
            published = true
        }
    }

    private static func sessionLeaseName(_ session: UUID) -> String {
        ".session_\(session.uuidString).lock"
    }

    private static func tryLockLease(_ fd: Int32) -> Bool {
        var record = Darwin.flock()
        record.l_type = Int16(F_WRLCK)
        record.l_whence = Int16(SEEK_SET)
        record.l_start = 0
        record.l_len = 0
        return Darwin.fcntl(fd, F_SETLK, &record) == 0
    }

    struct Locations {
        let exportDirectory: URL
        let stagingDirectory: URL
        let workDirectory: URL
        let stagedIPA: URL
    }

    static func locations(documentsDirectory: URL, applicationSupportDirectory: URL) -> Locations {
        let stagingDirectory = applicationSupportDirectory.appendingPathComponent(
            "EagleDecryptStaging", isDirectory: true
        )
        return locations(documentsDirectory: documentsDirectory, stagingDirectory: stagingDirectory)
    }

    private static func locations(documentsDirectory: URL, stagingDirectory: URL) -> Locations {
        let exportDirectory = documentsDirectory.appendingPathComponent("Decrypted", isDirectory: true)
        return Locations(
            exportDirectory: exportDirectory,
            stagingDirectory: stagingDirectory,
            workDirectory: workDirectory(in: stagingDirectory),
            stagedIPA: stagedIPA(in: stagingDirectory)
        )
    }

    /// Prefer persistent private storage; a host that cannot set the backup
    /// exclusion may still export through the app's private temporary directory.
    static func prepareLocations(
        documentsDirectory: URL,
        applicationSupportDirectory: URL?,
        temporaryDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> Locations {
        if let applicationSupportDirectory {
            let primary = locations(
                documentsDirectory: documentsDirectory,
                applicationSupportDirectory: applicationSupportDirectory
            )
            do {
                try prepareStagingDirectory(
                    primary.stagingDirectory,
                    outside: documentsDirectory,
                    fileManager: fileManager
                )
                try SessionLeases.shared.hold(in: primary.stagingDirectory)
                return primary
            } catch {
                // The primary root was not used for an export, so leave it untouched.
            }
        }

        let fallback = locations(
            documentsDirectory: documentsDirectory,
            stagingDirectory: temporaryDirectory.appendingPathComponent(
                "EagleDecryptStaging", isDirectory: true
            )
        )
        try prepareStagingDirectory(
            fallback.stagingDirectory,
            outside: documentsDirectory,
            excludeFromBackup: false,
            fileManager: fileManager
        )
        try SessionLeases.shared.hold(in: fallback.stagingDirectory)
        return fallback
    }

    /// App Support is outside the Documents tree exposed through File Sharing.
    /// Reject an existing symlink at the staging root before making a copy.
    static func prepareStagingDirectory(
        _ directory: URL,
        outside documentsDirectory: URL? = nil,
        excludeFromBackup: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var info = stat()
        guard lstat(directory.path, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if let documentsDirectory {
            guard let stagingPath = resolvedPath(directory),
                  let documentsPath = resolvedPath(documentsDirectory),
                  stagingPath != documentsPath,
                  !stagingPath.hasPrefix(documentsPath + "/") else {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        if excludeFromBackup {
            var directory = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            guard try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
                .isExcludedFromBackup == true else {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
    }

    private static func resolvedPath(_ directory: URL) -> String? {
        directory.path.withCString { path in
            guard let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    /// Stream one verified copy into an opened Documents/Decrypted directory.
    /// The public name appears only after the complete file has been synced.
    static func publishIPA(
        from source: URL,
        documentsDirectory: URL,
        baseName: String,
        forceCopyForTesting: Bool = false,
        afterCopiedChunk: ((Int64) throws -> Void)? = nil
    ) throws -> URL {
        guard !baseName.isEmpty, baseName != ".", baseName != "..",
              !baseName.contains("/"), !baseName.contains("\\") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let sourceDirectory = source.deletingLastPathComponent()
        let sourceName = source.lastPathComponent
        let sourceDirectoryFD = sourceDirectory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard sourceDirectoryFD >= 0 else { throw posixError() }
        defer { _ = Darwin.close(sourceDirectoryFD) }
        let sourceFD = sourceName.withCString {
            Darwin.openat(sourceDirectoryFD, $0,
                          O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }
        guard sourceFD >= 0 else { throw posixError() }
        defer { _ = Darwin.close(sourceFD) }
        var sourceInfo = stat()
        guard fstat(sourceFD, &sourceInfo) == 0,
              (sourceInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              sourceInfo.st_nlink == 1,
              sourceInfo.st_size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let documentsFD = documentsDirectory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }
        guard documentsFD >= 0 else { throw posixError() }
        defer { _ = Darwin.close(documentsFD) }
        let directoryName = "Decrypted"
        let exportFD = directoryName.withCString {
            Darwin.openat(documentsFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard exportFD >= 0 else { throw posixError() }
        defer { _ = Darwin.close(exportFD) }

        // On the normal same-volume path the completed archive needs neither
        // another full-size allocation nor a second pass over its bytes.
        if !forceCopyForTesting {
            guard Darwin.fsync(sourceFD) == 0 else { throw posixError() }
            for attempt in 0..<1_000 {
                guard fileIsSame(in: sourceDirectoryFD, name: sourceName, as: sourceInfo),
                      directoryIsVisible(documentsFD: documentsFD, exportFD: exportFD,
                                         documentsDirectory: documentsDirectory) else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let visibleName = attempt == 0
                    ? "\(baseName).ipa"
                    : "\(baseName)-\(UUID().uuidString).ipa"
                let result = sourceName.withCString { from in
                    visibleName.withCString { to in
                        Darwin.renameatx_np(sourceDirectoryFD, from, exportFD, to,
                                            UInt32(RENAME_EXCL))
                    }
                }
                if result == 0 {
                    guard fileIsSame(in: exportFD, name: visibleName, as: sourceInfo),
                          directoryIsVisible(documentsFD: documentsFD, exportFD: exportFD,
                                             documentsDirectory: documentsDirectory) else {
                        if fileIsSame(in: exportFD, name: visibleName, as: sourceInfo) {
                            _ = visibleName.withCString { Darwin.unlinkat(exportFD, $0, 0) }
                        }
                        throw CocoaError(.fileWriteNoPermission)
                    }
                    return documentsDirectory.appendingPathComponent(
                        "Decrypted", isDirectory: true
                    ).appendingPathComponent(visibleName)
                }
                if errno == EXDEV { break }
                guard errno == EEXIST else { throw posixError() }
            }
        }

        let hiddenName = ".export_\(sessionID.uuidString)-\(UUID().uuidString).ipa"
        var hiddenFD = hiddenName.withCString {
            Darwin.openat(exportFD, $0, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard hiddenFD >= 0 else { throw posixError() }
        defer { if hiddenFD >= 0 { _ = Darwin.close(hiddenFD) } }
        var hiddenInfo = stat()
        guard fstat(hiddenFD, &hiddenInfo) == 0 else {
            let failure = posixError()
            _ = hiddenName.withCString { Darwin.unlinkat(exportFD, $0, 0) }
            throw failure
        }
        defer {
            if fileIsSame(in: exportFD, name: hiddenName, as: hiddenInfo) {
                _ = hiddenName.withCString { Darwin.unlinkat(exportFD, $0, 0) }
            }
        }

        var sourceHash = SHA256()
        var targetHash = SHA256()
        var copiedBytes: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(sourceFD, $0.baseAddress, $0.count)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw posixError()
            }
            if count == 0 { break }
            guard copiedBytes <= sourceInfo.st_size - Int64(count) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            sourceHash.update(data: Data(buffer.prefix(count)))
            var written = 0
            while written < count {
                let result = buffer.withUnsafeBytes { bytes in
                    Darwin.write(hiddenFD, bytes.baseAddress!.advanced(by: written), count - written)
                }
                if result < 0 {
                    if errno == EINTR { continue }
                    throw posixError()
                }
                guard result > 0 else { throw CocoaError(.fileWriteUnknown) }
                written += result
            }
            copiedBytes += Int64(count)
            try afterCopiedChunk?(copiedBytes)
        }
        guard copiedBytes == sourceInfo.st_size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard Darwin.fsync(hiddenFD) == 0 else { throw posixError() }
        guard Darwin.lseek(hiddenFD, 0, SEEK_SET) == 0 else { throw posixError() }
        var checkedBytes: Int64 = 0
        while checkedBytes < copiedBytes {
            let wanted = min(buffer.count, Int(copiedBytes - checkedBytes))
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(hiddenFD, $0.baseAddress, wanted)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw posixError()
            }
            guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
            targetHash.update(data: Data(buffer.prefix(count)))
            checkedBytes += Int64(count)
        }
        var completedInfo = stat()
        guard fstat(hiddenFD, &completedInfo) == 0,
              completedInfo.st_size == copiedBytes,
              sourceHash.finalize() == targetHash.finalize(),
              directoryIsVisible(documentsFD: documentsFD, exportFD: exportFD,
                                 documentsDirectory: documentsDirectory) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let closeResult = Darwin.close(hiddenFD)
        hiddenFD = -1
        guard closeResult == 0 else { throw posixError() }

        for attempt in 0..<1_000 {
            guard fileIsSame(in: exportFD, name: hiddenName, as: hiddenInfo) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let visibleName = attempt == 0
                ? "\(baseName).ipa"
                : "\(baseName)-\(UUID().uuidString).ipa"
            let result = hiddenName.withCString { from in
                visibleName.withCString { to in
                    Darwin.renameatx_np(exportFD, from, exportFD, to, UInt32(RENAME_EXCL))
                }
            }
            if result == 0 {
                guard fileIsSame(in: exportFD, name: visibleName, as: hiddenInfo),
                      directoryIsVisible(documentsFD: documentsFD, exportFD: exportFD,
                                         documentsDirectory: documentsDirectory) else {
                    if fileIsSame(in: exportFD, name: visibleName, as: hiddenInfo) {
                        _ = visibleName.withCString { Darwin.unlinkat(exportFD, $0, 0) }
                    }
                    throw CocoaError(.fileWriteNoPermission)
                }
                return documentsDirectory.appendingPathComponent(
                    "Decrypted", isDirectory: true
                ).appendingPathComponent(visibleName)
            }
            guard errno == EEXIST else { throw posixError() }
        }
        throw CocoaError(.fileWriteOutOfSpace)
    }

    private static func fileIsSame(in directoryFD: Int32, name: String, as original: stat) -> Bool {
        var current = stat()
        let result = name.withCString {
            Darwin.fstatat(directoryFD, $0, &current, AT_SYMLINK_NOFOLLOW)
        }
        return result == 0 && current.st_dev == original.st_dev &&
            current.st_ino == original.st_ino &&
            (current.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG)
    }

    private static func directoryIsVisible(
        documentsFD: Int32, exportFD: Int32, documentsDirectory: URL
    ) -> Bool {
        var openedDocuments = stat()
        var visibleDocuments = stat()
        var openedExport = stat()
        var visibleExport = stat()
        let exportResult = "Decrypted".withCString {
            Darwin.fstatat(documentsFD, $0, &visibleExport, AT_SYMLINK_NOFOLLOW)
        }
        return fstat(documentsFD, &openedDocuments) == 0 &&
            stat(documentsDirectory.path, &visibleDocuments) == 0 &&
            fstat(exportFD, &openedExport) == 0 && exportResult == 0 &&
            openedDocuments.st_dev == visibleDocuments.st_dev &&
            openedDocuments.st_ino == visibleDocuments.st_ino &&
            openedExport.st_dev == visibleExport.st_dev &&
            openedExport.st_ino == visibleExport.st_ino &&
            (visibleExport.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    static func workDirectory(in directory: URL) -> URL {
        directory.appendingPathComponent(
            ".tmp_\(sessionID.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
    }

    static func stagedIPA(in directory: URL) -> URL {
        directory.appendingPathComponent(
            ".export_\(sessionID.uuidString)-\(UUID().uuidString).ipa"
        )
    }

    /// Remove only attempts from sessions that created a lease and whose
    /// process no longer holds it. Pre-lease work and completed IPAs stay put.
    @discardableResult
    static func pruneDeadSessions(
        in directory: URL, fileManager: FileManager = .default
    ) -> Int {
        let rootFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return 0 }
        defer { _ = Darwin.close(rootFD) }
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
            return 0
        }
        var removed = 0
        for name in names.sorted() where name.hasPrefix(".session_") && name.hasSuffix(".lock") {
            let identifier = String(name.dropFirst(".session_".count).dropLast(".lock".count))
            guard let session = UUID(uuidString: identifier), session != sessionID else { continue }
            let fd = name.withCString {
                Darwin.openat(rootFD, $0, O_RDWR | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            }
            guard fd >= 0 else { continue }
            defer { _ = Darwin.close(fd) }
            var original = stat()
            guard fstat(fd, &original) == 0,
                  (original.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  original.st_nlink == 1,
                  tryLockLease(fd) else { continue }
            var visible = stat()
            guard name.withCString({
                Darwin.fstatat(rootFD, $0, &visible, AT_SYMLINK_NOFOLLOW)
            }) == 0,
                visible.st_dev == original.st_dev,
                visible.st_ino == original.st_ino else { continue }
            removed += pruneOrphans(
                in: directory, currentSession: sessionID,
                eligibleSession: session, fileManager: fileManager
            )
            guard let remaining = try? fileManager.contentsOfDirectory(
                atPath: directory.path
            ) else { continue }
            let hasRemainingAttempt = remaining.contains { entry in
                let identifier: String
                if entry.hasPrefix(".tmp_") {
                    identifier = String(entry.dropFirst(".tmp_".count))
                } else if entry.hasPrefix(".export_"), entry.hasSuffix(".ipa") {
                    identifier = String(entry.dropFirst(".export_".count).dropLast(".ipa".count))
                } else { return false }
                return self.session(in: identifier) == session
            }
            if !hasRemainingAttempt, name.withCString({
                Darwin.fstatat(rootFD, $0, &visible, AT_SYMLINK_NOFOLLOW)
            }) == 0,
                visible.st_dev == original.st_dev,
                visible.st_ino == original.st_ino {
                _ = name.withCString { Darwin.unlinkat(rootFD, $0, 0) }
            }
        }
        return removed
    }

    @discardableResult
    static func pruneOrphans(
        in directory: URL,
        currentSession: UUID = sessionID,
        eligibleSession: UUID? = nil,
        fileManager: FileManager = .default
    ) -> Int {
        var rootInfo = stat()
        guard lstat(directory.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              let entries = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
              ) else { return 0 }
        var removed = 0
        for entry in entries {
            let name = entry.lastPathComponent
            let identifier: String
            let expectedType: mode_t
            if name.hasPrefix(".tmp_") {
                identifier = String(name.dropFirst(".tmp_".count))
                expectedType = mode_t(S_IFDIR)
            } else if name.hasPrefix(".export_"), name.hasSuffix(".ipa") {
                identifier = String(name.dropFirst(".export_".count).dropLast(".ipa".count))
                expectedType = mode_t(S_IFREG)
            } else { continue }
            if let eligibleSession {
                guard session(in: identifier) == eligibleSession else { continue }
            } else {
                guard isPreviousAttempt(identifier, currentSession: currentSession) else { continue }
            }
            var entryInfo = stat()
            guard lstat(entry.path, &entryInfo) == 0,
                  (entryInfo.st_mode & mode_t(S_IFMT)) == expectedType else { continue }
            do {
                try fileManager.removeItem(at: entry)
                removed += 1
            } catch { continue }
        }
        return removed
    }

    private static func isPreviousAttempt(_ identifier: String, currentSession: UUID) -> Bool {
        // Pre-session builds wrote .tmp_<UUID> and .export_<UUID>.ipa.
        if UUID(uuidString: identifier) != nil { return true }
        guard let owner = session(in: identifier) else { return false }
        return owner != currentSession
    }

    private static func session(in identifier: String) -> UUID? {
        let parts = identifier.split(separator: "-")
        guard parts.count == 10,
              let session = UUID(uuidString: parts.prefix(5).joined(separator: "-")),
              UUID(uuidString: parts.suffix(5).joined(separator: "-")) != nil else { return nil }
        return session
    }
}

/// Copies the entire source bundle before any binary is modified or archived.
enum EagleDecryptBundleStaging {
    private enum StagingError: LocalizedError {
        case unsupportedEntry

        var errorDescription: String? {
            "The app bundle contains a link or special file that cannot be exported safely."
        }
    }

    static func copyBundle(from source: URL, to destination: URL,
                           fileManager: FileManager = .default) throws {
        var rootInfo = stat()
        guard lstat(source.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            throw StagingError.unsupportedEntry
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        guard let sourcePath = source.path.withCString({ path -> String? in
            guard let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }) else { throw CocoaError(.fileReadUnknown) }
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: source, includingPropertiesForKeys: nil,
            errorHandler: { _, error in enumerationError = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }
        for case let item as URL in enumerator {
            guard item.path.hasPrefix(sourcePath + "/") else { throw CocoaError(.fileReadUnknown) }
            let relative = String(item.path.dropFirst(sourcePath.count + 1))
            let target = destination.appendingPathComponent(relative)
            var info = stat()
            guard lstat(item.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
                try fileManager.copyItem(at: item, to: target)
            } else {
                throw StagingError.unsupportedEntry
            }
        }
        if let enumerationError { throw enumerationError }
    }
}

/// Current preparation state and native app-decrypt operations used by the view.
final class EagleAppDecryptAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let engineReady: () -> Bool
    private let log: (String) -> Void
    private let installLogCallback: () -> Void
    private let processID: (String) -> pid_t
    private let encryptionStatus: (String, String) -> Int32
    private let pathEncryptionStatus: (String) -> Int32
    private let launchApplication: (String) -> Int32
    private let decryptBinary: (String, pid_t, String) -> Int32

    var isSandboxReady: Bool { sandboxReady() }
    var isEngineReady: Bool { engineReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        engineReady: @escaping () -> Bool,
        log: @escaping (String) -> Void,
        installLogCallback: @escaping () -> Void,
        processID: @escaping (String) -> pid_t,
        encryptionStatus: @escaping (String, String) -> Int32,
        pathEncryptionStatus: @escaping (String) -> Int32,
        launchApplication: @escaping (String) -> Int32,
        decryptBinary: @escaping (String, pid_t, String) -> Int32
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.engineReady = engineReady
        self.log = log
        self.installLogCallback = installLogCallback
        self.processID = processID
        self.encryptionStatus = encryptionStatus
        self.pathEncryptionStatus = pathEncryptionStatus
        self.launchApplication = launchApplication
        self.decryptBinary = decryptBinary
    }

    func startLogging() { installLogCallback() }
    func record(_ message: String) { log(message) }
    func pid(for executable: String) -> pid_t { processID(executable) }
    func encryption(of bundlePath: String, executable: String) -> Int32 {
        encryptionStatus(bundlePath, executable)
    }
    func encryption(of binaryPath: String) -> Int32 { pathEncryptionStatus(binaryPath) }
    func launch(_ bundleID: String) -> Int32 { launchApplication(bundleID) }
    func decrypt(_ binaryPath: String, pid: pid_t, to outputPath: String) -> Int32 {
        decryptBinary(binaryPath, pid, outputPath)
    }

    /// The bundle has already been copied into Eagle's private work directory.
    /// Read and replace that copy instead of reopening the installed app path.
    func decryptStagedBinary(at path: String, pid: pid_t) -> Int32 {
        decryptBinary(path, pid, path)
    }

    static func legacy(manager: EagleAccessManager) -> EagleAppDecryptAccess {
        EagleAppDecryptAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            engineReady: { manager.dsready },
            log: { manager.logmsg($0) },
            installLogCallback: {
                set_log_callback { message in
                    guard let message else { return }
                    let text = String(cString: message)
                    DispatchQueue.main.async {
                        EagleAccessManager.shared.logmsg("(decrypt) \(text)")
                    }
                }
            },
            processID: { find_process_pid($0) },
            encryptionStatus: { is_encrypted($0, $1) },
            pathEncryptionStatus: { is_encrypted_path($0) },
            launchApplication: { launch_app($0) },
            decryptBinary: { decrypt_binary_pid($0, $1, $2) }
        )
    }
}
