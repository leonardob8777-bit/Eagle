import Foundation
import Combine
import Darwin
import CryptoKit

/// Reserves the Passcode cache across snapshots, downloads, writes and rollback.
/// Callers acquire and release on the main actor before starting background work.
@MainActor
final class EaglePasscodeOperationGate {
    static let shared = EaglePasscodeOperationGate()

    private var activeToken: UUID?

    private init() {}

    var isBusy: Bool { activeToken != nil }

    func begin() -> UUID? {
        guard activeToken == nil else { return nil }
        let token = UUID()
        activeToken = token
        return token
    }

    func end(_ token: UUID) {
        guard activeToken == token else { return }
        activeToken = nil
    }

    static var busyMessage: String {
        EagleLocalization.text(
            en: "Another passcode change is in progress. Wait for it to finish and try again.",
            es: "Hay otro cambio del código en curso. Espera a que termine e inténtalo de nuevo."
        )
    }
}

final class EaglePasscodeThemeManager: ObservableObject {
    static let shared = EaglePasscodeThemeManager()

    @Published var isApplying = false
    @Published var progress: Double = 0
    @Published var message = ""

    private let fm = FileManager.default
    private let fileAccess: EaglePasscodeFileAccess
    private let backupLocations: EaglePasscodeBackupLocations
    private let defaults: UserDefaults
    private let styleJournal: EagleStylePasscodeMutationJournal
    private let styleApplicationSupportDirectory: URL
    private static let previouslyAppliedKey = "eagle.passcode.appliedOriginalPaths"
    private static let receiptRequiredKey = "eagle.passcode.receiptRequiredPaths"
    private static let maximumReceiptBytes = 1024

    private nonisolated struct OriginalReceipt: Codable, Equatable {
        let version: Int
        let path: String
        let byteCount: Int
        let sha256: String
        let targetDevice: UInt64?
        let targetInode: UInt64?

        var identity: EaglePasscodeFileAccess.FileIdentity? {
            guard version == 2, let targetDevice, let targetInode else { return nil }
            return .init(device: targetDevice, inode: targetInode)
        }
    }

    private enum ReceiptState {
        case absent
        case valid(OriginalReceipt)
        case invalid
    }

    init(
        fileAccess: EaglePasscodeFileAccess = .live,
        backupLocations: EaglePasscodeBackupLocations = .live,
        defaults: UserDefaults = .standard,
        styleJournal: EagleStylePasscodeMutationJournal = .shared,
        styleApplicationSupportDirectory: URL = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
    ) {
        self.fileAccess = fileAccess
        self.backupLocations = backupLocations
        self.defaults = defaults
        self.styleJournal = styleJournal
        self.styleApplicationSupportDirectory = styleApplicationSupportDirectory
    }

    private func previouslyAppliedPaths() -> Set<String>? {
        guard let saved = defaults.object(forKey: Self.previouslyAppliedKey) else { return [] }
        guard let paths = saved as? [String], paths.count <= 4096 else { return nil }
        return Set(paths)
    }

    private func markOriginalRequired(_ targetPath: String) -> Bool {
        guard var paths = previouslyAppliedPaths() else { return false }
        if paths.contains(targetPath) { return true }
        guard paths.count < 4096 else { return false }
        paths.insert(targetPath)
        defaults.set(paths.sorted(), forKey: Self.previouslyAppliedKey)
        return previouslyAppliedPaths()?.contains(targetPath) == true
    }

    private func receiptRequiredPaths() -> Set<String>? {
        guard let saved = defaults.object(forKey: Self.receiptRequiredKey) else { return [] }
        guard let paths = saved as? [String], paths.count <= 4096 else { return nil }
        return Set(paths)
    }

    private func markReceiptRequired(_ targetPath: String) -> Bool {
        guard var paths = receiptRequiredPaths() else { return false }
        if paths.contains(targetPath) { return true }
        guard paths.count < 4096 else { return false }
        paths.insert(targetPath)
        defaults.set(paths.sorted(), forKey: Self.receiptRequiredKey)
        return receiptRequiredPaths()?.contains(targetPath) == true
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The alternate probe runs off the main actor before a provider session
    /// exists. It may admit one empty file only from an exact durable v2
    /// receipt plus its verified original, without constructing a UI manager.
    nonisolated static func receiptTargetPathForProbe(_ path: String) -> String {
        path.hasPrefix("/private/var/")
            ? String(path.dropFirst("/private".count)) : path
    }

    nonisolated static func canRecoverEmptyTargetForProbe(
        _ path: String, device: UInt64, inode: UInt64,
        backupLocations: EaglePasscodeBackupLocations = .live
    ) -> Bool {
        let receiptPath = receiptTargetPathForProbe(path)
        let locations = backupLocations
        let backup = locations.currentURL(for: receiptPath)
        let receiptRoot = locations.currentDirectory.deletingLastPathComponent()
            .appendingPathComponent("OriginalReceipts", isDirectory: true)
        let slot = SHA256.hash(data: Data(backup.lastPathComponent.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let receiptURL = receiptRoot.appendingPathComponent(slot).appendingPathExtension("json")
        for directory in [receiptRoot.deletingLastPathComponent(), receiptRoot,
                          locations.currentDirectory] {
            var info = stat()
            guard Darwin.lstat(directory.path, &info) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
        }
        var receiptInfo = stat()
        guard Darwin.lstat(receiptURL.path, &receiptInfo) == 0,
              receiptInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              receiptInfo.st_nlink == 1,
              receiptInfo.st_size > 0, receiptInfo.st_size <= 1024,
              let encoded = try? EagleBoundedDownloadedData.read(
                at: receiptURL, maximumBytes: 1024
              ), encoded.count == Int(receiptInfo.st_size),
              let receipt = try? JSONDecoder().decode(OriginalReceipt.self, from: encoded),
              receipt.version == 2, receipt.path == receiptPath,
              receipt.targetDevice == device, receipt.targetInode == inode,
              receipt.byteCount > 0, receipt.byteCount <= 8 * 1024 * 1024,
              receipt.sha256.utf8.count == 64,
              receipt.sha256.utf8.allSatisfy({
                  (48...57).contains($0) || (97...102).contains($0)
              }) else { return false }
        var backupInfo = stat()
        guard Darwin.lstat(backup.path, &backupInfo) == 0,
              backupInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              backupInfo.st_nlink == 1,
              backupInfo.st_size == receipt.byteCount,
              let original = try? EagleBoundedDownloadedData.read(
                at: backup, maximumBytes: 8 * 1024 * 1024
              ), original.count == receipt.byteCount else { return false }
        let digest = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
        return digest == receipt.sha256
    }

    private var receiptRoot: URL {
        backupLocations.currentDirectory.deletingLastPathComponent()
            .appendingPathComponent("OriginalReceipts", isDirectory: true)
    }

    private func receiptURL(for targetPath: String) -> URL {
        // The existing backup filename is not injective: a slash and an
        // underscore can map to the same name. Share a receipt slot for that
        // destination, then require its exact target path when reading.
        let backupName = backupURLFor(targetPath: targetPath).lastPathComponent
        return receiptRoot.appendingPathComponent(digest(Data(backupName.utf8)))
            .appendingPathExtension("json")
    }

    private func receiptState(for targetPath: String) -> ReceiptState {
        // Do not accept a receipt supplied through a relocated directory.
        for directory in [receiptRoot.deletingLastPathComponent(), receiptRoot] {
            var info = stat()
            guard Darwin.lstat(directory.path, &info) == 0 else {
                return errno == ENOENT ? .absent : .invalid
            }
            let kind = info.st_mode & mode_t(S_IFMT)
            // A redirected receipt directory supplies no trusted evidence.
            // Existing Lara copies without a receipt remain readable.
            if kind == mode_t(S_IFLNK) { return .absent }
            guard kind == mode_t(S_IFDIR) else { return .invalid }
        }
        let url = receiptURL(for: targetPath)
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0 else {
            return errno == ENOENT ? .absent : .invalid
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1,
              info.st_size > 0, info.st_size <= Self.maximumReceiptBytes,
              let data = readCompleteBackup(at: url, maximumBytes: Self.maximumReceiptBytes),
              let receipt = try? JSONDecoder().decode(OriginalReceipt.self, from: data),
              (receipt.version == 1 && receipt.targetDevice == nil && receipt.targetInode == nil ||
               receipt.version == 2 && receipt.targetDevice != nil && receipt.targetInode != nil),
              receipt.path == targetPath,
              receipt.byteCount > 0, receipt.byteCount <= 8 * 1024 * 1024,
              receipt.sha256.utf8.count == 64,
              receipt.sha256.utf8.allSatisfy({
                  (48...57).contains($0) || (97...102).contains($0)
              }) else {
            return .invalid
        }
        return .valid(receipt)
    }

    private func persistReceipt(_ data: Data, for targetPath: String,
                                identity: EaglePasscodeFileAccess.FileIdentity?) -> Bool {
        let expected = OriginalReceipt(
            version: identity == nil ? 1 : 2, path: targetPath,
            byteCount: data.count, sha256: digest(data),
            targetDevice: identity?.device, targetInode: identity?.inode
        )
        do {
            let parent = receiptRoot.deletingLastPathComponent()
            var initialParent = stat()
            guard Darwin.lstat(parent.path, &initialParent) == 0,
                  initialParent.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
            if !fm.fileExists(atPath: receiptRoot.path) {
                try fm.createDirectory(
                    at: receiptRoot, withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700]
                )
            }
            var finalParent = stat()
            var rootInfo = stat()
            guard Darwin.lstat(parent.path, &finalParent) == 0,
                  finalParent.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                  finalParent.st_dev == initialParent.st_dev,
                  finalParent.st_ino == initialParent.st_ino,
                  Darwin.lstat(receiptRoot.path, &rootInfo) == 0,
                  rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
            switch receiptState(for: targetPath) {
            case .valid(let prior):
                return prior == expected
            case .invalid:
                return false
            case .absent:
                break
            }
            let encoded = try JSONEncoder().encode(expected)
            guard encoded.count <= Self.maximumReceiptBytes else { return false }
            try encoded.write(to: receiptURL(for: targetPath), options: .atomic)
            guard syncSavedFileAndDirectories(at: receiptURL(for: targetPath)) else { return false }
            if case .valid(let saved) = receiptState(for: targetPath) {
                return saved == expected
            }
        } catch {}
        return false
    }

    private func matchesReceipt(_ data: Data, _ receipt: OriginalReceipt) -> Bool {
        data.count == receipt.byteCount && digest(data) == receipt.sha256
    }

    /// A first system write may begin only after both the backup and receipt
    /// have reached their files and containing directories.
    private func syncSavedFileAndDirectories(at url: URL) -> Bool {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        var info = stat()
        let fileSynced = fstat(fd, &info) == 0 &&
            info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            info.st_nlink == 1 && fsync(fd) == 0
        _ = Darwin.close(fd)
        guard fileSynced else { return false }
        var directory = url.deletingLastPathComponent()
        for _ in 0..<3 {
            let directoryFD = Darwin.open(directory.path,
                                          O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directoryFD >= 0 else { return false }
            var directoryInfo = stat()
            let synced = fstat(directoryFD, &directoryInfo) == 0 &&
                directoryInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
                fsync(directoryFD) == 0
            _ = Darwin.close(directoryFD)
            guard synced else { return false }
            directory.deleteLastPathComponent()
        }
        return true
    }

    private func readTarget(_ path: String, maximumSize: Int,
                            allowEmpty: Bool = false) -> Data? {
        switch receiptState(for: path) {
        case .valid(let receipt):
            if let identity = receipt.identity {
                if let readBound = fileAccess.readBound {
                    return readBound(path, maximumSize, allowEmpty, identity)
                }
                // DarkSword retains its ordinary nonempty read path for a v2
                // backup created by Hotd0g. It never gains empty recovery.
                guard !allowEmpty else { return nil }
                return fileAccess.read(path, maximumSize)
            }
        case .invalid:
            return nil
        case .absent:
            break
        }
        guard !allowEmpty else { return nil }
        return fileAccess.read(path, maximumSize)
    }

    private func writeTarget(_ path: String, data: Data,
                             allowEmptyTarget: Bool = false) -> EaglePasscodeWriteResult {
        switch receiptState(for: path) {
        case .valid(let receipt):
            if let identity = receipt.identity {
                if let writeBound = fileAccess.writeBound {
                    return writeBound(path, data, allowEmptyTarget, identity)
                }
                guard !allowEmptyTarget else {
                    return EaglePasscodeWriteResult(ok: false, message: "Unbound empty target refused")
                }
                return fileAccess.write(path, data)
            }
        case .invalid:
            return EaglePasscodeWriteResult(ok: false, message: "Passcode receipt invalid")
        case .absent:
            break
        }
        guard !allowEmptyTarget else {
            return EaglePasscodeWriteResult(ok: false, message: "Unbound empty target refused")
        }
        return fileAccess.write(path, data)
    }

    func canRecoverEmptyTarget(_ path: String,
                               identity: EaglePasscodeFileAccess.FileIdentity) -> Bool {
        guard case .valid(let receipt) = receiptState(for: path),
              receipt.identity == identity,
              originalDataIfAvailable(targetPath: path) != nil else { return false }
        return true
    }

    func canRecoverEmptyTarget(_ path: String) -> Bool {
        guard let identity = fileAccess.fileIdentity?(path) else { return false }
        return canRecoverEmptyTarget(path, identity: identity)
    }

    private func originalIsDurableForWrite(_ targetPath: String) -> Bool {
        switch receiptState(for: targetPath) {
        case .valid:
            return syncSavedFileAndDirectories(at: receiptURL(for: targetPath)) &&
                syncSavedFileAndDirectories(at: backupURLFor(targetPath: targetPath))
        case .invalid:
            return false
        case .absent:
            // A legacy original is reused without publishing a new receipt.
            return true
        }
    }

    func createDirectoriesIfNeeded() {
        try? fm.createDirectory(
            at: backupLocations.currentDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    /// Prepare every selected direct target before PasscodeView writes the
    /// first digit. A saved direct original remains usable; a new one cannot
    /// be inferred from a Styles-owned or uncertain current image.
    @discardableResult
    func preflightFirstBackups(targetPaths: [String]) throws -> [String: Data] {
        guard !targetPaths.isEmpty else { return [:] }
        let paths = Set(targetPaths).sorted()
        let firstCopies = Set(paths.filter { !hasBackup(targetPath: $0) })
        // Complete admission first. A later unsafe target must not cause an
        // earlier target's new backup to be published during this selection.
        for path in paths {
            guard !path.isEmpty else { throw uncertainStylesOriginal() }
            if hasBackup(targetPath: path) {
                guard originalDataIfAvailable(targetPath: path) != nil else {
                    throw missingOriginal()
                }
                continue
            }
            switch receiptState(for: path) {
            case .absent:
                try requireSafeFirstBackup(at: path)
            case .valid(let receipt):
                guard let current = fileAccess.read(path, 8 * 1024 * 1024),
                      matchesReceipt(current, receipt) else {
                    throw missingOriginal()
                }
            case .invalid:
                throw missingOriginal()
            }
        }
        // Backup publication is per path. It may leave safe backups if a
        // later publication fails, but no system digit is written here.
        for path in paths {
            guard backupIfNeeded(targetPath: path),
                  originalDataIfAvailable(targetPath: path) != nil else {
                throw missingOriginal()
            }
        }
        var snapshots: [String: Data] = [:]
        for path in paths {
            guard let current = readTarget(path, maximumSize: 8 * 1024 * 1024),
                  !current.isEmpty else { throw missingOriginal() }
            if firstCopies.contains(path) {
                guard current == originalDataIfAvailable(targetPath: path) else {
                    throw changedSincePreflight()
                }
            }
            snapshots[path] = current
        }
        return snapshots
    }

    private func missingOriginal() -> NSError {
        NSError(domain: "PasscodeTheme", code: 4, userInfo: [
            NSLocalizedDescriptionKey: EagleLocalization.text(
                en: "The saved digit image is missing or unreadable.",
                es: "Falta la imagen guardada del número o no se puede leer."
            )
        ])
    }

    private func changedSincePreflight() -> NSError {
        NSError(domain: "PasscodeTheme", code: 12, userInfo: [
            NSLocalizedDescriptionKey: EagleLocalization.text(
                en: "A digit changed after its original was saved. No new image was written.",
                es: "Un número cambió después de guardar su original. No se escribió ninguna imagen nueva."
            )
        ])
    }

    private func uncertainStylesOriginal() -> NSError {
        NSError(domain: "PasscodeTheme", code: 11, userInfo: [
            NSLocalizedDescriptionKey: EagleLocalization.text(
                en: "Eagle cannot verify a new Passcode backup while an earlier style or Guardian recovery is active or uncertain. If Settings shows Restore saved appearance, use it before applying a Passcode theme.",
                es: "Eagle no puede verificar una nueva copia del código mientras un estilo anterior o una recuperación de Guardian esté activa o sea incierta. Si en Ajustes aparece Restaurar apariencia guardada, úsala antes de aplicar un tema del código."
            )
        ])
    }

    private func requireSafeFirstBackup(at targetPath: String) throws {
        let state: EagleStylePasscodeMutationJournal.State
        do {
            state = try styleJournal.load()
        } catch {
            throw uncertainStylesOriginal()
        }
        switch state {
        case .active:
            throw uncertainStylesOriginal()
        case .released(let entries):
            guard let entry = entries.first(where: { $0.path == targetPath }),
                  styleJournal.matchesReleased(
                    [entry], read: { fileAccess.read($0, $1) }
                  ) else {
                throw uncertainStylesOriginal()
            }
        case .absent:
            guard EaglePasscodeStyleOriginalPresence.scan(
                applicationSupportDirectory: styleApplicationSupportDirectory
            ) == .absent else {
                throw uncertainStylesOriginal()
            }
        }
    }

    func backupIfNeeded(targetPath: String) -> Bool {
        createDirectoriesIfNeeded()
        let backupURL = backupURLFor(targetPath: targetPath)

        if hasBackup(targetPath: targetPath) { return true }
        let identityBefore = fileAccess.fileIdentity?(targetPath)
        if fileAccess.fileIdentity != nil && identityBefore == nil { return false }
        let original = fileAccess.read(targetPath, 8 * 1024 * 1024)
        guard let original, !original.isEmpty else { return false }
        if let identityBefore,
           fileAccess.fileIdentity?(targetPath) != identityBefore { return false }
        switch receiptState(for: targetPath) {
        case .valid(let receipt):
            // Recreate a lost copy only when the current digit is byte-for-byte
            // the original recorded before Eagle's first write.
            guard matchesReceipt(original, receipt),
                  (receipt.identity == nil || receipt.identity == identityBefore),
                  markReceiptRequired(targetPath) else { return false }
        case .invalid:
            return false
        case .absent:
            // Earlier direct/legacy originals have no receipt. Preserve their
            // read path, but never infer a new original after an Apply.
            guard (try? requireSafeFirstBackup(at: targetPath)) != nil else { return false }
            guard previouslyAppliedPaths()?.contains(targetPath) == false,
                  receiptRequiredPaths()?.contains(targetPath) == false,
                  persistReceipt(original, for: targetPath, identity: identityBefore),
                  markReceiptRequired(targetPath) else { return false }
        }
        do {
            try original.write(to: backupURL, options: .atomic)
        } catch {
            return false
        }
        guard syncSavedFileAndDirectories(at: backupURL) else { return false }
        return originalDataIfAvailable(targetPath: targetPath) == original
    }

    func hasBackup(targetPath: String) -> Bool {
        fm.fileExists(atPath: backupURLFor(targetPath: targetPath).path) ||
            fm.fileExists(atPath: legacyBackupURLFor(targetPath: targetPath).path)
    }

    func originalDataIfAvailable(targetPath: String) -> Data? {
        switch receiptState(for: targetPath) {
        case .valid(let receipt):
            guard let current = readCompleteBackup(at: backupURLFor(targetPath: targetPath)),
                  matchesReceipt(current, receipt) else { return nil }
            return current
        case .invalid:
            return nil
        case .absent:
            guard receiptRequiredPaths()?.contains(targetPath) == false else { return nil }
            if let current = readCompleteBackup(at: backupURLFor(targetPath: targetPath)) {
                return current
            }
            return readCompleteBackup(at: legacyBackupURLFor(targetPath: targetPath))
        }
    }

    /// Styles may use its current snapshot only for a target with no known
    /// original and no history of a direct Apply. An unreadable known original
    /// must stop Styles before it saves Undo or writes any digit.
    func originalDataForStyleSnapshot(targetPath: String, currentData: Data) -> Data? {
        guard !targetPath.isEmpty,
              !currentData.isEmpty, currentData.count <= 8 * 1024 * 1024,
              let appliedPaths = previouslyAppliedPaths(),
              let requiredPaths = receiptRequiredPaths() else { return nil }

        let currentURL = backupURLFor(targetPath: targetPath)
        let legacyURL = legacyBackupURLFor(targetPath: targetPath)
        switch receiptState(for: targetPath) {
        case .valid:
            if let original = originalDataIfAvailable(targetPath: targetPath) {
                return original
            }
            // A present but damaged copy cannot be replaced. When the copy
            // vanished, backupIfNeeded still requires the current target to
            // match the receipt before rebuilding it.
            guard !backupCouldExist(at: currentURL),
                  !backupCouldExist(at: legacyURL),
                  backupIfNeeded(targetPath: targetPath) else { return nil }
            return originalDataIfAvailable(targetPath: targetPath)
        case .invalid:
            return nil
        case .absent:
            if backupCouldExist(at: currentURL) || backupCouldExist(at: legacyURL) {
                return originalDataIfAvailable(targetPath: targetPath)
            }
            guard !appliedPaths.contains(targetPath),
                  !requiredPaths.contains(targetPath) else { return nil }
            return currentData
        }
    }

    private func backupCouldExist(at url: URL) -> Bool {
        var info = stat()
        if Darwin.lstat(url.path, &info) == 0 { return true }
        return errno != ENOENT
    }

    private func readCompleteBackup(at url: URL, maximumBytes: Int = 8 * 1024 * 1024) -> Data? {
        // Opening the backup itself with O_NOFOLLOW prevents an imported or
        // damaged symlink from redirecting an apply/restore to unrelated data.
        // O_NONBLOCK also keeps a substituted pipe from blocking this path.
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var initial = stat()
        guard Darwin.fstat(descriptor, &initial) == 0,
              initial.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              initial.st_nlink == 1,
              initial.st_size > 0, initial.st_size <= maximumBytes else {
            return nil
        }

        var data = Data(count: Int(initial.st_size))
        let complete = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let start = buffer.baseAddress else { return false }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(descriptor, start.advanced(by: offset), buffer.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if count == 0 { return false }
                offset += count
            }
            return true
        }
        guard complete else { return nil }

        var final = stat()
        guard Darwin.fstat(descriptor, &final) == 0,
              final.st_dev == initial.st_dev,
              final.st_ino == initial.st_ino,
              final.st_size == initial.st_size,
              final.st_mtimespec.tv_sec == initial.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec == initial.st_mtimespec.tv_nsec else {
            return nil
        }
        var extra: UInt8 = 0
        let extraCount = Darwin.read(descriptor, &extra, 1)
        guard extraCount == 0 else { return nil }
        return data
    }

    func restoreBackup(targetPath: String) throws {
        guard let data = originalDataIfAvailable(targetPath: targetPath),
              !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The saved digit image is missing or unreadable.",
                    es: "Falta la imagen guardada del número o no se puede leer."
                )
            ])
        }
        let emptyRecoveryAllowed = canRecoverEmptyTarget(targetPath)
        guard let previous = readTarget(
            targetPath, maximumSize: 8 * 1024 * 1024,
            allowEmpty: emptyRecoveryAllowed
        ), previous.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "PasscodeTheme", code: 9, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The current digit could not be read before restoration.",
                    es: "No se pudo leer el número actual antes de restaurarlo."
                )
            ])
        }
        if previous == data { return }
        let overwrite = writeTarget(targetPath, data: data,
                                    allowEmptyTarget: previous.isEmpty)
        let restored = readTarget(targetPath, maximumSize: 8 * 1024 * 1024)
        guard overwrite.ok && restored == data else {
            if previous.isEmpty {
                // The empty file is damage, not a theme to roll back to. Retry
                // only the verified original on the same receipted inode.
                let retry = writeTarget(targetPath, data: data,
                                        allowEmptyTarget: true)
                if retry.ok && readTarget(targetPath, maximumSize: 8 * 1024 * 1024) == data {
                    return
                }
                throw NSError(domain: "PasscodeTheme", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "The original digit could not be verified. Its backup is retained for another Restore attempt.",
                        es: "No se pudo verificar el número original. Su copia se conserva para intentar Restaurar otra vez."
                    )
                ])
            }
            var recovered = restored == previous
            if !recovered {
                let rollback = writeTarget(targetPath, data: previous)
                recovered = rollback.ok &&
                    readTarget(targetPath, maximumSize: 8 * 1024 * 1024) == previous
            }
            throw NSError(domain: "PasscodeTheme", code: 7, userInfo: [
                NSLocalizedDescriptionKey: recovered
                    ? EagleLocalization.text(
                        en: "The saved digit image was not verified. The previous image is preserved.",
                        es: "No se verificó la imagen guardada del número. Se conserva la imagen anterior."
                    )
                    : EagleLocalization.text(
                        en: "The saved digit image and recovery could not be verified. Its backup is retained.",
                        es: "No se pudieron verificar la imagen guardada del número ni la recuperación. Se conserva su copia."
                    )
            ])
        }
    }

    func restoreAll(
        basePath: String,
        verifiedTargets: [String]? = nil,
        logmsg: ((String) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        var currentTargets: [String] = []
        if let verifiedTargets {
            let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
            guard verifiedTargets.count <= 160,
                  Set(verifiedTargets).count == verifiedTargets.count,
                  verifiedTargets.allSatisfy({ path in
                      guard path.hasPrefix(prefix), path.utf8.count <= prefix.utf8.count + 512 else {
                          return false
                      }
                      let relative = path.dropFirst(prefix.count)
                      let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
                      return !parts.isEmpty && parts.count <= 7 &&
                          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) &&
                          relative.lowercased().hasSuffix(".png") &&
                          EaglePasscodeDigitFilename.digit(in: String(relative)) != nil
                  }) else {
                throw NSError(domain: "PasscodeTheme", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: EagleLocalization.text(
                                en: "The exact Passcode cache and an original digit could not be verified. No files were changed.",
                                es: "No se pudieron verificar la caché exacta del código ni un número original. No se cambió ningún archivo."
                              )])
            }
            currentTargets = verifiedTargets
        } else {
            guard let enumerator = fm.enumerator(atPath: basePath) else {
                throw NSError(domain: "PasscodeTheme", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: "Failed to enumerate cache"])
            }
            for case let file as String in enumerator {
                guard file.lowercased().hasSuffix(".png") else { continue }
                let fullPath = "\(basePath)/\(file)"
                if EaglePasscodeDigitFilename.digit(in: file) != nil {
                    currentTargets.append(fullPath)
                }
            }
        }

        // Compare Eagle and inherited Lara backups only for this exact cache
        // layout. A missing target with either original backup makes a
        // complete restore impossible and must be reported before changing
        // any other digit. Only a known retired mask-bold with an exact
        // counterpart in a complete current white layout may be left archived.
        // Unrelated historical layouts remain untouched.
        let prefix = backupURLFor(targetPath: basePath + "/").lastPathComponent
        let targetNames = Set(currentTargets.map { backupURLFor(targetPath: $0).lastPathComponent })
        let retiredMaskBoldPaths = EaglePasscodeDigitFilename.retiredMaskBoldPaths(currentTargets: currentTargets)
        let retiredMaskBoldNames = Set(retiredMaskBoldPaths.map { backupURLFor(targetPath: $0).lastPathComponent })
        for (store, directory) in [("eagle", backupLocations.currentDirectory),
                                   ("inherited", backupLocations.legacyDirectory)]
            where fm.fileExists(atPath: directory.path) {
            let backupNames = try fm.contentsOfDirectory(atPath: directory.path)
            let missingTargets = backupNames.filter { name in
                name.hasPrefix(prefix) &&
                    name.lowercased().hasSuffix(".png") &&
                    EaglePasscodeDigitFilename.digit(in: name) != nil &&
                    !targetNames.contains(name) && !retiredMaskBoldNames.contains(name)
            }
            if let logmsg {
                let retiredCount = backupNames.filter { retiredMaskBoldNames.contains($0) }.count
                let names = missingTargets.sorted().prefix(16).map {
                    String($0.dropFirst(prefix.count).prefix(160))
                }
                let namesJSON = (try? JSONSerialization.data(withJSONObject: names))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                logmsg("(eagle.passcode.restore-layout) store=\(store) retiredKnown=\(retiredCount) missingUnknown=\(missingTargets.count) names=\(namesJSON)")
            }
            guard missingTargets.isEmpty else {
                throw NSError(domain: "PasscodeTheme", code: 10, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "A saved digit image has no matching file in the current passcode layout. No digits were changed.",
                        es: "Una imagen guardada de un número no tiene archivo correspondiente en el diseño actual del código. No se cambió ningún número."
                    )
                ])
            }
        }
        // A lost backup for an already changed digit cannot disappear from
        // Restore's work list. A receipted copy may be rebuilt only when the
        // current digit still matches its recorded original bytes.
        let cachePrefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        guard let appliedPaths = previouslyAppliedPaths(),
              appliedPaths.filter({ $0.hasPrefix(cachePrefix) }).sorted().allSatisfy({
                  retiredMaskBoldPaths.contains($0) ||
                      (currentTargets.contains($0) &&
                       (hasBackup(targetPath: $0) || backupIfNeeded(targetPath: $0)))
              }) else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "A saved digit image is missing or unreadable. No digits were changed.",
                    es: "Falta una imagen guardada de un número o no se puede leer. No se cambió ningún número."
                )
            ])
        }
        let allTargets = currentTargets.filter { hasBackup(targetPath: $0) }

        guard !allTargets.isEmpty else {
            throw NSError(domain: "PasscodeTheme", code: 5, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "No saved digit images were found to restore.",
                    es: "No se encontraron imágenes guardadas de los números para restaurar."
                )
            ])
        }
        // Reject known incomplete inputs before restoring any digit. The
        // per-file restore still rereads and verifies both sides because a
        // backup or target can change after this preflight.
        for path in allTargets {
            guard originalDataIfAvailable(targetPath: path) != nil else {
                throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "A saved digit image is missing or unreadable. No digits were changed.",
                        es: "Falta una imagen guardada de un número o no se puede leer. No se cambió ningún número."
                    )
                ])
            }
            guard let current = readTarget(
                path, maximumSize: 8 * 1024 * 1024,
                allowEmpty: canRecoverEmptyTarget(path)
            ), current.count <= 8 * 1024 * 1024 else {
                throw NSError(domain: "PasscodeTheme", code: 9, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "A current digit could not be read. No digits were changed.",
                        es: "No se pudo leer un número actual. No se cambió ningún número."
                    )
                ])
            }
        }
        var failures: [String] = []
        for path in allTargets {
            do {
                try restoreBackup(targetPath: path)
                logmsg?("restored \(path)")
            } catch {
                failures.append(error.localizedDescription)
                logmsg?("failed to restore \(path): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            throw NSError(domain: "PasscodeTheme", code: 6, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "Could not restore \(failures.count) digit files. Saved backups are retained.",
                    es: "No se pudieron restaurar \(failures.count) archivos de números. Se conservan las copias guardadas."
                ) + "\n" + failures.joined(separator: "\n")
            ])
        }
    }

    func applyImage(data: Data, to targetPath: String,
                    expectedCurrent: Data? = nil) throws {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "PasscodeTheme", code: 8, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The selected digit image is empty or exceeds 8 MB.",
                    es: "La imagen del número seleccionado está vacía o supera los 8 MB."
                )
            ])
        }
        let snapshots = try preflightFirstBackups(targetPaths: [targetPath])
        guard let preflightCurrent = snapshots[targetPath],
              expectedCurrent == nil || expectedCurrent == preflightCurrent else {
            throw changedSincePreflight()
        }
        guard let original = originalDataIfAvailable(targetPath: targetPath),
              !original.isEmpty, original.count <= 8 * 1024 * 1024 else {
            throw NSError(
                domain: "PasscodeTheme",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The previous digit image could not be saved.",
                    es: "No se pudo guardar la imagen anterior del número."
                )]
            )
        }
        guard originalIsDurableForWrite(targetPath) else { throw missingOriginal() }
        guard markOriginalRequired(targetPath) else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The saved digit image is missing or unreadable.",
                    es: "Falta la imagen guardada del número o no se puede leer."
                )
            ])
        }
        // Roll back to the current theme on failure, while keeping the original
        // digit backup available for an explicit Restore.
        func readCurrent() -> Data? {
            readTarget(targetPath, maximumSize: 8 * 1024 * 1024)
        }
        guard let previous = readCurrent(), !previous.isEmpty else {
            throw NSError(domain: "PasscodeTheme", code: 9, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The current digit could not be saved before applying the image.",
                    es: "No se pudo guardar el número actual antes de aplicar la imagen."
                )
            ])
        }
        guard previous == preflightCurrent else { throw changedSincePreflight() }
        let overwrite = writeTarget(targetPath, data: data)
        let applied = readCurrent()
        guard overwrite.ok, applied == data else {
            var recovered = applied == previous
            if !recovered {
                let rollback = writeTarget(targetPath, data: previous)
                recovered = rollback.ok && readCurrent() == previous
            }
            let detail = recovered
                ? EagleLocalization.text(
                    en: "The digit was not applied. The previous image is preserved.",
                    es: "El número no se aplicó. Se conserva la imagen anterior."
                )
                : EagleLocalization.text(
                    en: "The digit could not be applied or recovered. Its saved backup is retained; use Restore to retry recovery.",
                    es: "No se pudo aplicar ni recuperar el número. Se conserva su copia guardada; usa Restaurar para reintentar la recuperación."
                )
            throw NSError(domain: "PasscodeTheme", code: 2, userInfo: [NSLocalizedDescriptionKey: detail])
        }
        let filename = (targetPath as NSString).lastPathComponent.lowercased()
        if EaglePasscodeDigitFilename.digit(in: targetPath) == "0",
           filename.hasSuffix("--white.png") || filename.hasSuffix("--white-bold.png") {
            EaglePasscodeImageDiagnostics.verifiedApplyLines(
                original: original, currentBefore: previous, selected: data
            ).forEach { globallogger.log($0) }
        }
    }

    private func backupURLFor(targetPath: String) -> URL {
        backupLocations.currentURL(for: targetPath)
    }

    private func legacyBackupURLFor(targetPath: String) -> URL {
        backupLocations.legacyURL(for: targetPath)
    }
}
