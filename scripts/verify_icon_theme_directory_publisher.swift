import Foundation

nonisolated final class FailingMoveFileManager: FileManager, @unchecked Sendable {
    let failRecovery: Bool
    init(failRecovery: Bool) { self.failRecovery = failRecovery; super.init() }

    override func moveItem(at source: URL, to destination: URL) throws {
        if source.lastPathComponent.hasPrefix(".theme-import-") ||
           (failRecovery && source.lastPathComponent.hasPrefix(".theme-previous-")) {
            throw CocoaError(.fileWriteUnknown)
        }
        try super.moveItem(at: source, to: destination)
    }
}

nonisolated final class FailingPriorMoveFileManager: FileManager, @unchecked Sendable {
    override func moveItem(at source: URL, to destination: URL) throws {
        if destination.lastPathComponent.hasPrefix(".theme-previous-") {
            throw CocoaError(.fileWriteUnknown)
        }
        try super.moveItem(at: source, to: destination)
    }
}

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        precondition(EagleIconThemeDirectoryPublisher.sanitizedName("Blue / Night") == "Blue _ Night")
        for unsafe in ["", ".", "..", ".theme-import-fake", ".theme-previous-fake", ".theme-recovery-fake"] {
            precondition(EagleIconThemeDirectoryPublisher.sanitizedName(unsafe) == "Imported Theme")
        }
        precondition(EagleIconThemeDirectoryPublisher.sanitizedName(".oculto") == ".oculto")
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-icon-publish-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        func fixture(_ name: String) throws -> (URL, URL, URL) {
            let folder = root.appendingPathComponent(name)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let old = folder.appendingPathComponent("MyTheme", isDirectory: true)
            let draft = folder.appendingPathComponent(".theme-import-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: old, withIntermediateDirectories: false)
            try fm.createDirectory(at: draft, withIntermediateDirectories: false)
            try Data("old".utf8).write(to: old.appendingPathComponent("icon.png"))
            try Data("new".utf8).write(to: draft.appendingPathComponent("icon.png"))
            return (folder, old, draft)
        }
        func backups(_ folder: URL) throws -> [URL] {
            try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
                $0.lastPathComponent.hasPrefix(".theme-previous-")
            }
        }
        func manifests(_ folder: URL) throws -> [URL] {
            try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
                $0.lastPathComponent.hasPrefix(".theme-recovery-")
            }
        }

        let (successRoot, success, successDraft) = try fixture("success")
        try EagleIconThemeDirectoryPublisher.publish(staging: successDraft, to: success)
        let newIcon = try Data(contentsOf: success.appendingPathComponent("icon.png"))
        let successBackups = try backups(successRoot)
        precondition(newIcon == Data("new".utf8) && successBackups.isEmpty)
        let successManifests = try manifests(successRoot)
        precondition(successManifests.isEmpty)

        let (failureRoot, failure, failureDraft) = try fixture("failure")
        do {
            try EagleIconThemeDirectoryPublisher.publish(
                staging: failureDraft, to: failure, fileManager: FailingMoveFileManager(failRecovery: false)
            )
            preconditionFailure("Failed publication was accepted")
        } catch { }
        let oldIcon = try Data(contentsOf: failure.appendingPathComponent("icon.png"))
        let failureBackups = try backups(failureRoot)
        precondition(oldIcon == Data("old".utf8) && failureBackups.isEmpty)

        let (priorRoot, prior, priorDraft) = try fixture("prior-move")
        do {
            try EagleIconThemeDirectoryPublisher.publish(
                staging: priorDraft, to: prior, fileManager: FailingPriorMoveFileManager()
            )
            preconditionFailure("Failed old-theme move was accepted")
        } catch { }
        let priorIcon = try Data(contentsOf: prior.appendingPathComponent("icon.png"))
        let priorBackups = try backups(priorRoot)
        let priorManifests = try manifests(priorRoot)
        precondition(priorIcon == Data("old".utf8) && priorBackups.isEmpty && priorManifests.isEmpty)

        let (symlinkRoot, symlinkTheme, symlinkDraft) = try fixture("old-symlink")
        try fm.removeItem(at: symlinkTheme)
        let symlinkTarget = root.appendingPathComponent("old-symlink-target", isDirectory: true)
        try fm.createDirectory(at: symlinkTarget, withIntermediateDirectories: false)
        try Data("outside".utf8).write(to: symlinkTarget.appendingPathComponent("icon.png"))
        try fm.createSymbolicLink(at: symlinkTheme, withDestinationURL: symlinkTarget)
        do {
            try EagleIconThemeDirectoryPublisher.publish(staging: symlinkDraft, to: symlinkTheme)
            preconditionFailure("Existing symlink theme was accepted")
        } catch { }
        let targetIcon = try Data(contentsOf: symlinkTarget.appendingPathComponent("icon.png"))
        let symlinkValues = try symlinkTheme.resourceValues(forKeys: [.isSymbolicLinkKey])
        precondition(targetIcon == Data("outside".utf8) && symlinkValues.isSymbolicLink == true)
        let symlinkBackups = try backups(symlinkRoot)
        let symlinkManifests = try manifests(symlinkRoot)
        precondition(symlinkBackups.isEmpty && symlinkManifests.isEmpty)

        let (recoveryRoot, recovery, recoveryDraft) = try fixture("recovery")
        var retained: URL?
        do {
            try EagleIconThemeDirectoryPublisher.publish(
                staging: recoveryDraft, to: recovery, fileManager: FailingMoveFileManager(failRecovery: true)
            )
            preconditionFailure("Failed recovery was accepted")
        } catch EagleIconThemeDirectoryPublisher.PublishError.recoveryRequired(let backup, _, _) {
            retained = backup
        }
        precondition(retained != nil && !fm.fileExists(atPath: recovery.path))
        let retainedBackups = try backups(recoveryRoot)
        let retainedIcon = try Data(contentsOf: retained!.appendingPathComponent("icon.png"))
        precondition(retainedBackups.map(\.standardizedFileURL) == [retained!.standardizedFileURL] &&
                     retainedIcon == Data("old".utf8))
        let recoveryManifests = try manifests(recoveryRoot)
        precondition(recoveryManifests.count == 1)
        let stillPending = EagleIconThemeDirectoryPublisher.recoverInterrupted(
            in: recoveryRoot, fileManager: FailingMoveFileManager(failRecovery: true)
        )
        precondition(stillPending == Set(["MyTheme"]))
        precondition(EagleIconThemeDirectoryPublisher.recoverInterrupted(in: recoveryRoot).isEmpty)
        let restoredIcon = try Data(contentsOf: recovery.appendingPathComponent("icon.png"))
        precondition(restoredIcon == Data("old".utf8))
        let recoveredBackups = try backups(recoveryRoot)
        let recoveredManifests = try manifests(recoveryRoot)
        precondition(recoveredBackups.isEmpty && recoveredManifests.isEmpty)

        let (presentRoot, present, presentDraft) = try fixture("present")
        do {
            try EagleIconThemeDirectoryPublisher.publish(
                staging: presentDraft, to: present, fileManager: FailingMoveFileManager(failRecovery: true)
            )
            preconditionFailure("Interrupted publication was accepted")
        } catch EagleIconThemeDirectoryPublisher.PublishError.recoveryRequired { }
        try fm.createDirectory(at: present, withIntermediateDirectories: false)
        try Data("current".utf8).write(to: present.appendingPathComponent("icon.png"))
        precondition(EagleIconThemeDirectoryPublisher.recoverInterrupted(in: presentRoot).isEmpty)
        let currentIcon = try Data(contentsOf: present.appendingPathComponent("icon.png"))
        precondition(currentIcon == Data("current".utf8))
        let presentBackups = try backups(presentRoot)
        let presentManifests = try manifests(presentRoot)
        precondition(presentBackups.count == 1 && presentManifests.count == 1)

        let unicodeFolder = root.appendingPathComponent("unicode", isDirectory: true)
        try fm.createDirectory(at: unicodeFolder, withIntermediateDirectories: false)
        let unicodeName = String(repeating: "界", count: 60) + " 🌙"
        let unicodeTheme = unicodeFolder.appendingPathComponent(unicodeName, isDirectory: true)
        let unicodeDraft = unicodeFolder.appendingPathComponent(".theme-import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: unicodeTheme, withIntermediateDirectories: false)
        try fm.createDirectory(at: unicodeDraft, withIntermediateDirectories: false)
        try Data("unicode-old".utf8).write(to: unicodeTheme.appendingPathComponent("icon.png"))
        try Data("unicode-new".utf8).write(to: unicodeDraft.appendingPathComponent("icon.png"))
        do {
            try EagleIconThemeDirectoryPublisher.publish(
                staging: unicodeDraft, to: unicodeTheme, fileManager: FailingMoveFileManager(failRecovery: true)
            )
            preconditionFailure("Interrupted Unicode publication was accepted")
        } catch EagleIconThemeDirectoryPublisher.PublishError.recoveryRequired { }
        precondition(EagleIconThemeDirectoryPublisher.recoverInterrupted(in: unicodeFolder).isEmpty)
        let unicodeRestored = try Data(contentsOf: unicodeTheme.appendingPathComponent("icon.png"))
        precondition(unicodeRestored == Data("unicode-old".utf8))

        let unrelated = root.appendingPathComponent("unrelated", isDirectory: true)
        try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let unrelatedBackup = unrelated.appendingPathComponent(".theme-previous-unrelated", isDirectory: true)
        try fm.createDirectory(at: unrelatedBackup, withIntermediateDirectories: false)
        let unrelatedManifest = unrelated.appendingPathComponent(".theme-recovery-not-a-uuid.json")
        try Data("{\"version\":1,\"destinationName\":\"Wrong\"}".utf8).write(to: unrelatedManifest)
        let linkedID = UUID().uuidString
        let linkedBackup = unrelated.appendingPathComponent(".theme-previous-" + linkedID, isDirectory: true)
        try fm.createDirectory(at: linkedBackup, withIntermediateDirectories: false)
        let externalManifest = root.appendingPathComponent("external-manifest.json")
        try Data("{\"version\":1,\"destinationName\":\"Linked\"}".utf8).write(to: externalManifest)
        let linkedManifest = unrelated.appendingPathComponent(".theme-recovery-" + linkedID + ".json")
        try fm.createSymbolicLink(at: linkedManifest, withDestinationURL: externalManifest)
        precondition(EagleIconThemeDirectoryPublisher.recoverInterrupted(in: unrelated).isEmpty)
        precondition(fm.fileExists(atPath: unrelatedBackup.path) && fm.fileExists(atPath: linkedBackup.path))
        precondition(!fm.fileExists(atPath: unrelated.appendingPathComponent("Linked").path))

        let (invalidRoot, invalid, _) = try fixture("invalid")
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        do {
            try EagleIconThemeDirectoryPublisher.publish(staging: outside, to: invalid)
            preconditionFailure("Staging outside the theme directory was accepted")
        } catch { }
        let invalidIcon = try Data(contentsOf: invalid.appendingPathComponent("icon.png"))
        let invalidBackups = try backups(invalidRoot)
        precondition(invalidIcon == Data("old".utf8) && invalidBackups.isEmpty)

        for (index, unsafe) in [".", "..", ".theme-import-fake", ".theme-previous-fake", ".theme-recovery-fake"].enumerated() {
            let (_, original, draft) = try fixture("unsafe-\(index)")
            let unsafeDestination = original.deletingLastPathComponent()
                .appendingPathComponent(unsafe, isDirectory: true)
            do {
                try EagleIconThemeDirectoryPublisher.publish(staging: draft, to: unsafeDestination)
                preconditionFailure("Unsafe destination was accepted: " + unsafe)
            } catch { }
            let unchanged = try Data(contentsOf: original.appendingPathComponent("icon.png"))
            precondition(unchanged == Data("old".utf8))
            precondition(fm.fileExists(atPath: draft.path))
        }

        print("PASS: icon publication, interrupted recovery, destination protection, Unicode names and unrelated/symlink metadata")
    }
}
