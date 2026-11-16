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
        if fileManager.fileExists(atPath: backup) {
            return files.readCompletePreferLocal(path: backup, maximumSize: maximumSize) != nil ? .existing : .failed
        }
        guard let data = files.readCompletePreferLocal(path: source, maximumSize: maximumSize),
              files.writePreferLocal(path: backup, data: data),
              files.readCompletePreferLocal(path: backup, maximumSize: maximumSize) == data else { return .failed }
        return .created
    }
}
