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

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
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

        let (successRoot, success, successDraft) = try fixture("success")
        try EagleIconThemeDirectoryPublisher.publish(staging: successDraft, to: success)
        let newIcon = try Data(contentsOf: success.appendingPathComponent("icon.png"))
        let successBackups = try backups(successRoot)
        precondition(newIcon == Data("new".utf8) && successBackups.isEmpty)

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

        print("PASS: icon theme publish replaces complete draft, restores old theme on failure and retains recoverable backup")
    }
}
