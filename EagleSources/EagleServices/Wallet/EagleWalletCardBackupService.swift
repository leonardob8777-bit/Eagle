import CryptoKit
import Darwin
import Foundation

enum EagleWalletCardBackupResult: Equatable {
    case existing
    case created
    case failed
}

/// Wallet's first-copy rule for card artwork and pass.json. A failed source
/// read or backup write must be reported so the caller can stop the edit.
@MainActor
struct EagleWalletCardBackupService {
    let files: EagleWalletCardFileAccess
    var fileManager: FileManager = .default
    var defaults: UserDefaults = .standard
    var receiptRoot: URL = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
    )[0].appendingPathComponent("EagleWalletBackupReceipts", isDirectory: true)
    private static let invalidBackupsKey = "eagle.wallet.invalidBackups"
    private static let maximumReceiptBytes = 1024

    private struct BackupReceipt: Codable, Equatable {
        let version: Int
        let path: String
        let byteCount: Int
        let sha256: String
    }

    private enum ReceiptState {
        case absent
        case valid(BackupReceipt)
        case invalid
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func receiptURL(for backup: String) -> URL {
        let name = digest(Data(backup.utf8))
        return receiptRoot.appendingPathComponent(name).appendingPathExtension("json")
    }

    private func receiptState(for backup: String) -> ReceiptState {
        // Application Support is the receipt directory's immediate parent.
        // Reject a relocated parent before looking up a receipt by pathname.
        var parentInfo = stat()
        guard Darwin.lstat(receiptRoot.deletingLastPathComponent().path, &parentInfo) == 0 else {
            return errno == ENOENT ? .absent : .invalid
        }
        let parentKind = parentInfo.st_mode & mode_t(S_IFMT)
        // A relocated parent cannot supply a trusted receipt. Keep unmarked
        // legacy backups readable without following that link; marked new
        // backups still fail in readVerifiedBackup's absent-receipt branch.
        if parentKind == mode_t(S_IFLNK) { return .absent }
        guard parentKind == mode_t(S_IFDIR) else { return .invalid }
        var rootInfo = stat()
        guard Darwin.lstat(receiptRoot.path, &rootInfo) == 0 else {
            return errno == ENOENT ? .absent : .invalid
        }
        guard rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            return .invalid
        }
        let url = receiptURL(for: backup)
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0 else {
            return errno == ENOENT ? .absent : .invalid
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1,
              info.st_size > 0,
              info.st_size <= Self.maximumReceiptBytes,
              let data = try? EagleBoundedDownloadedData.read(
                at: url, maximumBytes: Self.maximumReceiptBytes
              ), data.count == Int(info.st_size),
              let receipt = try? JSONDecoder().decode(BackupReceipt.self, from: data),
              receipt.version == 1, receipt.path == backup,
              receipt.byteCount > 0,
              receipt.sha256.count == 64,
              receipt.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return .invalid
        }
        return .valid(receipt)
    }

    /// Publish the expected original bytes before any write into Wallet. The
    /// atomic receipt is checked again before the backup write begins. A
    /// process crash cannot interrupt the two writes in the opposite order.
    private func persistReceipt(_ data: Data, for backup: String) -> Bool {
        do {
            let parent = receiptRoot.deletingLastPathComponent()
            try fileManager.createDirectory(
                at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            var parentInfo = stat()
            guard Darwin.lstat(parent.path, &parentInfo) == 0,
                  parentInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
            try fileManager.createDirectory(
                at: receiptRoot, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            var currentParentInfo = stat()
            guard Darwin.lstat(parent.path, &currentParentInfo) == 0,
                  currentParentInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                  currentParentInfo.st_dev == parentInfo.st_dev,
                  currentParentInfo.st_ino == parentInfo.st_ino else { return false }
            var rootInfo = stat()
            guard Darwin.lstat(receiptRoot.path, &rootInfo) == 0,
                  rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
            let receipt = BackupReceipt(
                version: 1, path: backup, byteCount: data.count, sha256: digest(data)
            )
            switch receiptState(for: backup) {
            case .valid(let prior) where prior != receipt:
                // A lost backup must not silently turn current edited artwork
                // into a new "original" under the same Wallet path.
                return false
            case .invalid:
                return false
            default:
                break
            }
            let encoded = try JSONEncoder().encode(receipt)
            guard encoded.count <= Self.maximumReceiptBytes else { return false }
            let url = receiptURL(for: backup)
            try encoded.write(to: url, options: .atomic)
            if case .valid(let saved) = receiptState(for: backup) {
                return saved == receipt
            }
        } catch {}
        return false
    }

    private func receiptRequiredPaths() -> Set<String>? {
        // A present but malformed marker is uncertain, not an empty legacy
        // list. Treating it as [] could admit a partial new backup whose
        // receipt disappeared as an unreceipted original.
        guard defaults.object(forKey: Self.invalidBackupsKey) != nil else { return [] }
        guard let paths = defaults.stringArray(forKey: Self.invalidBackupsKey) else { return nil }
        return Set(paths)
    }

    private func markReceiptRequired(_ backup: String) -> Bool {
        guard var paths = receiptRequiredPaths() else { return false }
        paths.insert(backup)
        defaults.set(Array(paths).sorted(), forKey: Self.invalidBackupsKey)
        return receiptRequiredPaths() == paths
    }

    private func discardNewBackup(_ backup: String) {
        // Only called after this invocation attempted to create an absent backup.
        // Keep the pending marker if removal is denied or native storage is not visible.
        guard let attributes = try? fileManager.attributesOfItem(atPath: backup),
              (attributes[.type] as? FileAttributeType) == .typeRegular else { return }
        try? fileManager.removeItem(atPath: backup)
    }

    func readVerifiedBackup(path: String, maximumSize: Int) -> Data? {
        switch receiptState(for: path) {
        case .valid(let receipt):
            guard receipt.byteCount <= maximumSize,
                  let data = files.readCompletePreferLocal(path: path, maximumSize: maximumSize),
                  data.count == receipt.byteCount,
                  digest(data) == receipt.sha256 else { return nil }
            return data
        case .invalid:
            return nil
        case .absent:
            // A legacy pending marker without a receipt cannot prove that an
            // interrupted write finished. Preserve its fail-closed behavior.
            guard let requiredPaths = receiptRequiredPaths(),
                  !requiredPaths.contains(path) else {
                return nil
            }
            return files.readCompletePreferLocal(path: path, maximumSize: maximumSize)
        }
    }

    /// A backup inside Wallet may be visible only through the prepared VFS.
    /// This checks presence; readVerifiedBackup still validates its full bytes.
    func backupExists(path: String) -> Bool {
        fileManager.fileExists(atPath: path) ||
            (files.vfsReady() && files.vfsFileSize(path) >= 0)
    }

    func saveIfMissing(source: String, backup: String, maximumSize: Int) -> EagleWalletCardBackupResult {
        // A protected backup may be invisible to FileManager while still
        // existing in VFS. Never treat that original as a missing destination.
        if backupExists(path: backup) {
            return readVerifiedBackup(path: backup, maximumSize: maximumSize) != nil ? .existing : .failed
        }
        guard let data = files.readCompletePreferLocal(path: source, maximumSize: maximumSize) else { return .failed }
        guard receiptRequiredPaths() != nil else { return .failed }
        // The receipt must be published before the backup can be written. Keep
        // the marker afterward: if the receipt later disappears, the new
        // backup must not be mistaken for an unreceipted legacy backup.
        guard persistReceipt(data, for: backup) else { return .failed }
        guard markReceiptRequired(backup) else { return .failed }
        guard files.writePreferLocal(path: backup, data: data),
              files.readCompletePreferLocal(path: backup, maximumSize: maximumSize) == data else {
            discardNewBackup(backup)
            return .failed
        }
        return .created
    }
}
