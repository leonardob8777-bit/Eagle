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

    func saveIfMissing(source: String, backup: String, maximumSize: Int) -> EagleWalletCardBackupResult {
        guard !fileManager.fileExists(atPath: backup) else { return .existing }
        guard let data = files.readPreferLocal(path: source, maximumSize: maximumSize) else { return .failed }
        return files.writePreferLocal(path: backup, data: data) ? .created : .failed
    }
}
