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
    private static let invalidBackupsKey = "eagle.wallet.invalidBackups"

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
        guard !(defaults.stringArray(forKey: Self.invalidBackupsKey) ?? []).contains(path) else { return nil }
        return files.readCompletePreferLocal(path: path, maximumSize: maximumSize)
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
        // Persist before writing: a partial write must not become a trusted legacy
        // backup after a retry or app relaunch.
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
