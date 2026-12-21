import Foundation

/// The file-scoped route keeps XPC and full-file backup/readback off SwiftUI's
/// main actor. CardView still owns selection, operation gates and user prompts.
nonisolated final class EagleHotd0gWalletCardWorker: @unchecked Sendable {
    enum ArtworkResult {
        case unreadableCurrent
        case backupFailed
        case missingBackup
        case unreadableBackup
        case transaction(EagleVerifiedFileTransaction.Outcome)
    }

    enum SuffixResult {
        case unreadableCurrent
        case backupFailed
        case invalidDesired
        case missingBackup
        case unreadableBackup
        case transaction(EagleVerifiedFileTransaction.Outcome, String)
    }

    let files: EagleWalletCardFileAccess
    let artworkPath: String
    let artworkBackup: String
    let documentPath: String
    let documentBackup: String
    private let backup: EagleWalletCardBackupService

    init(files: EagleWalletCardFileAccess, artworkPath: String,
         artworkBackup: String, documentPath: String, documentBackup: String,
         backup: EagleWalletCardBackupService? = nil) {
        self.files = files
        self.artworkPath = artworkPath
        self.artworkBackup = artworkBackup
        self.documentPath = documentPath
        self.documentBackup = documentBackup
        self.backup = backup ?? EagleWalletCardBackupService(files: files)
    }

    func applyArtwork(_ desired: Data) -> ArtworkResult {
        let maximum = 16 * 1024 * 1024
        guard !desired.isEmpty, desired.count <= maximum,
              let previous = files.readCompletePreferLocal(
                path: artworkPath, maximumSize: maximum
              ) else { return .unreadableCurrent }
        guard backup.saveIfMissing(source: artworkPath, backup: artworkBackup,
                                   maximumSize: maximum) != .failed else {
            return .backupFailed
        }
        return .transaction(EagleVerifiedFileTransaction.run(
            previous: previous, desired: desired,
            write: { files.writePreferLocal(path: artworkPath, data: $0) },
            read: { files.readCompletePreferLocal(path: artworkPath, maximumSize: maximum) }
        ))
    }

    func restoreArtwork() -> ArtworkResult {
        let maximum = 16 * 1024 * 1024
        guard backup.backupExists(path: artworkBackup) else { return .missingBackup }
        guard let original = backup.readVerifiedBackup(
            path: artworkBackup, maximumSize: maximum
        ) else { return .unreadableBackup }
        guard let previous = files.readCompletePreferLocal(
            path: artworkPath, maximumSize: maximum
        ) else { return .unreadableCurrent }
        return .transaction(EagleVerifiedFileTransaction.run(
            previous: previous, desired: original,
            write: { files.writePreferLocal(path: artworkPath, data: $0) },
            read: { files.readCompletePreferLocal(path: artworkPath, maximumSize: maximum) }
        ))
    }

    func editSuffix(_ input: String) -> SuffixResult {
        let maximum = 512 * 1024
        guard let previous = files.readCompletePreferLocal(
            path: documentPath, maximumSize: maximum
        ), let document = EagleWalletPassDocument(data: previous) else {
            return .unreadableCurrent
        }
        guard backup.saveIfMissing(source: documentPath, backup: documentBackup,
                                   maximumSize: maximum) != .failed else {
            return .backupFailed
        }
        guard let edited = document.settingSuffix(input), edited.data.count <= maximum else {
            return .invalidDesired
        }
        return .transaction(EagleVerifiedFileTransaction.run(
            previous: previous, desired: edited.data,
            write: { files.writePreferLocal(path: documentPath, data: $0) },
            read: { files.readCompletePreferLocal(path: documentPath, maximumSize: maximum) }
        ), edited.trimmed)
    }

    func restoreSuffix() -> SuffixResult {
        let maximum = 512 * 1024
        guard backup.backupExists(path: documentBackup) else { return .missingBackup }
        guard let original = backup.readVerifiedBackup(
            path: documentBackup, maximumSize: maximum
        ), let document = EagleWalletPassDocument(data: original) else {
            return .unreadableBackup
        }
        guard let previous = files.readCompletePreferLocal(
            path: documentPath, maximumSize: maximum
        ) else { return .unreadableCurrent }
        return .transaction(EagleVerifiedFileTransaction.run(
            previous: previous, desired: original,
            write: { files.writePreferLocal(path: documentPath, data: $0) },
            read: { files.readCompletePreferLocal(path: documentPath, maximumSize: maximum) }
        ), document.suffix ?? "")
    }
}
