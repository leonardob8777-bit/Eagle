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

    /// Commit the expected original bytes before any write into Wallet. The
    /// receipt remains after success so an interrupted UserDefaults update
    /// cannot turn a partial backup into a trusted legacy backup.
    private func persistReceipt(_ data: Data, for backup: String) -> Bool {
        do {
            try fileManager.createDirectory(
                at: receiptRoot, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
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
            let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { return false }
            let fileSynced = Darwin.fsync(descriptor) == 0
            _ = Darwin.close(descriptor)
            guard fileSynced else { return false }
            let directory = Darwin.open(
                receiptRoot.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY
            )
            guard directory >= 0 else { return false }
            let directorySynced = Darwin.fsync(directory) == 0
            _ = Darwin.close(directory)
            guard directorySynced else { return false }
            if case .valid(let saved) = receiptState(for: backup) {
                return saved == receipt
            }
        } catch {}
        return false
    }

    private func mark(_ backup: String, invalid: Bool) {
        var paths = Set(defaults.stringArray(forKey: Self.invalidBackupsKey) ?? [])
        if invalid { paths.insert(backup) } else { paths.remove(backup) }
        defaults.set(Array(paths).sorted(), forKey: Self.invalidBackupsKey)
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
            guard !(defaults.stringArray(forKey: Self.invalidBackupsKey) ?? []).contains(path) else {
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
        // The receipt must be durable before the backup can be written. The
        // UserDefaults marker is retained for older backups without receipts.
        guard persistReceipt(data, for: backup) else { return .failed }
        mark(backup, invalid: true)
        guard files.writePreferLocal(path: backup, data: data),
              files.readCompletePreferLocal(path: backup, maximumSize: maximumSize) == data else {
            discardNewBackup(backup)
            return .failed
        }
        mark(backup, invalid: false)
        return .created
    }
}
