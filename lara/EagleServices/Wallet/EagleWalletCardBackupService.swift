import Foundation

/// Wallet's existing first-copy rule for card artwork and pass.json. The
/// caller still decides when to attempt a backup and whether to proceed.
@MainActor
struct EagleWalletCardBackupService {
    let files: EagleWalletCardFileAccess
    var fileManager: FileManager = .default

    func saveIfMissing(source: String, backup: String, maximumSize: Int) {
        guard !fileManager.fileExists(atPath: backup) else { return }
        guard let data = files.readPreferLocal(path: source, maximumSize: maximumSize) else { return }
        _ = files.writePreferLocal(path: backup, data: data)
    }
}
