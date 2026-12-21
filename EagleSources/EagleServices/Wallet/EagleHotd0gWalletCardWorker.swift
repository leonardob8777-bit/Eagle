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

    private func identityMatches(_ pin: EagleWalletCardBackupService.SourcePin,
                                 path: String) -> Bool {
        switch pin {
        case .legacy: return true
        case .pinned(let expected): return files.identity(path: path) == expected
        case .invalid: return false
        }
    }

    private func readCurrent(path: String, maximum: Int,
                             pin: EagleWalletCardBackupService.SourcePin) -> Data? {
        guard identityMatches(pin, path: path),
              let data = files.readCompletePreferLocal(path: path, maximumSize: maximum),
              identityMatches(pin, path: path) else { return nil }
        return data
    }

    private func verifiedTransaction(
        path: String, maximum: Int, previous: Data, desired: Data,
        pin: EagleWalletCardBackupService.SourcePin
    ) -> EagleVerifiedFileTransaction.Outcome {
        EagleVerifiedFileTransaction.run(
            previous: previous, desired: desired,
            write: { data in
                switch pin {
                case .legacy:
                    return files.writePreferLocal(path: path, data: data)
                case .pinned(let expected):
                    return files.writeExistingMatchingIdentity?(path, data, expected, false) ?? false
                case .invalid:
                    return false
                }
            },
            read: { readCurrent(path: path, maximum: maximum, pin: pin) }
        )
    }

    private func repairEmptyTarget(
        path: String, backupPath: String, maximum: Int, original: Data
    ) -> EagleVerifiedFileTransaction.Outcome? {
        guard let expected = backup.recoveryIdentityForEmptySource(
            source: path, backup: backupPath, verifiedOriginal: original
        ) else { return nil }
        // An empty rollback would preserve the damage. Make one checked write
        // of the verified original, then require full bytes and the same inode.
        let accepted = files.writeExistingMatchingIdentity?(path, original, expected, true) ?? false
        let observed = files.readCompletePreferLocal(path: path, maximumSize: maximum)
        let sameTarget = files.identity(path: path) == expected
        return accepted && observed == original && sameTarget ? .applied : .recoveryUnverified
    }

    func applyArtwork(_ desired: Data) -> ArtworkResult {
        let maximum = 16 * 1024 * 1024
        guard !desired.isEmpty, desired.count <= maximum,
              let previous = files.readCompletePreferLocal(
                path: artworkPath, maximumSize: maximum
              ) else { return .unreadableCurrent }
        guard backup.saveIfMissing(source: artworkPath, backup: artworkBackup,
                                   maximumSize: maximum,
                                   expectedSourceData: previous) != .failed else {
            return .backupFailed
        }
        let pin = backup.sourcePin(source: artworkPath, backup: artworkBackup)
        guard readCurrent(path: artworkPath, maximum: maximum, pin: pin) == previous else {
            return .unreadableCurrent
        }
        return .transaction(verifiedTransaction(
            path: artworkPath, maximum: maximum, previous: previous,
            desired: desired, pin: pin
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
        ) else {
            guard let outcome = repairEmptyTarget(
                path: artworkPath, backupPath: artworkBackup,
                maximum: maximum, original: original
            ) else { return .unreadableCurrent }
            return .transaction(outcome)
        }
        let pin = backup.sourcePin(source: artworkPath, backup: artworkBackup)
        guard readCurrent(path: artworkPath, maximum: maximum, pin: pin) == previous else {
            return .unreadableCurrent
        }
        return .transaction(verifiedTransaction(
            path: artworkPath, maximum: maximum, previous: previous,
            desired: original, pin: pin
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
                                   maximumSize: maximum,
                                   expectedSourceData: previous) != .failed else {
            return .backupFailed
        }
        guard let edited = document.settingSuffix(input), edited.data.count <= maximum else {
            return .invalidDesired
        }
        let pin = backup.sourcePin(source: documentPath, backup: documentBackup)
        guard readCurrent(path: documentPath, maximum: maximum, pin: pin) == previous else {
            return .unreadableCurrent
        }
        return .transaction(verifiedTransaction(
            path: documentPath, maximum: maximum, previous: previous,
            desired: edited.data, pin: pin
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
        ) else {
            guard let outcome = repairEmptyTarget(
                path: documentPath, backupPath: documentBackup,
                maximum: maximum, original: original
            ) else { return .unreadableCurrent }
            return .transaction(outcome, document.suffix ?? "")
        }
        let pin = backup.sourcePin(source: documentPath, backup: documentBackup)
        guard readCurrent(path: documentPath, maximum: maximum, pin: pin) == previous else {
            return .unreadableCurrent
        }
        return .transaction(verifiedTransaction(
            path: documentPath, maximum: maximum, previous: previous,
            desired: original, pin: pin
        ), document.suffix ?? "")
    }
}
