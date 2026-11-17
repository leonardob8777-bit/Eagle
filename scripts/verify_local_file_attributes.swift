import Foundation

// Attribute updates are recorded without changing host flags. Removal uses
// Foundation against the one scratch target allowed by this instance.
nonisolated final class RecordingFileManager: FileManager, @unchecked Sendable {
    let expectedPath: String
    let attributeError: NSError?
    let removalError: NSError?
    var operations: [String] = []
    var updates: [[FileAttributeKey: Any]] = []

    init(path: String, attributeError: NSError? = nil, removalError: NSError? = nil) {
        expectedPath = path
        self.attributeError = attributeError
        self.removalError = removalError
        super.init()
    }

    override func setAttributes(_ attributes: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
        precondition(path == expectedPath)
        operations.append("attributes")
        updates.append(attributes)
        if let attributeError { throw attributeError }
    }

    override func removeItem(atPath path: String) throws {
        precondition(path == expectedPath)
        operations.append("remove")
        if let removalError { throw removalError }
        try super.removeItem(atPath: path)
    }
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let neighbor = root.appendingPathComponent("keep.txt")
        let original = Data("preserve this neighboring file 🦅".utf8)
        try original.write(to: neighbor)

        func expectNeighbor() throws {
            let bytes = try Data(contentsOf: neighbor)
            precondition(bytes == original)
        }

        func expectImmutableOnly(_ manager: RecordingFileManager) {
            precondition(manager.updates.count == 1)
            let attributes = manager.updates[0]
            precondition(Set(attributes.keys) == Set([FileAttributeKey.immutable]))
            precondition((attributes[.immutable] as? NSNumber)?.boolValue == false)
        }

        func captureFailure(_ action: () throws -> Void) -> NSError {
            do {
                try action()
            } catch {
                return error as NSError
            }
            preconditionFailure("Expected removal to fail")
        }

        let version16 = RecordingFileManager(path: neighbor.path)
        EagleLocalFileAttributes.clearImmutableIfPossible(
            atPath: neighbor.path, fileManager: version16, systemMajorVersion: 16
        )
        precondition(version16.operations == ["attributes"])
        expectImmutableOnly(version16)
        try expectNeighbor()

        for version in [15, 17, 27] {
            let unsupported = RecordingFileManager(path: neighbor.path)
            EagleLocalFileAttributes.clearImmutableIfPossible(
                atPath: neighbor.path, fileManager: unsupported, systemMajorVersion: version
            )
            precondition(unsupported.operations.isEmpty && unsupported.updates.isEmpty)
        }
        try expectNeighbor()

        let flagError = NSError(domain: "EagleAttributeFixture", code: 71, userInfo: [
            NSLocalizedDescriptionKey: "Simulated immutable update failure",
        ])
        let failedUpdate = RecordingFileManager(path: neighbor.path, attributeError: flagError)
        EagleLocalFileAttributes.clearImmutableIfPossible(
            atPath: neighbor.path, fileManager: failedUpdate, systemMajorVersion: 16
        )
        precondition(failedUpdate.operations == ["attributes"])
        expectImmutableOnly(failedUpdate)
        try expectNeighbor()

        let file = root.appendingPathComponent("delete-file.txt")
        try Data("selected file".utf8).write(to: file)
        let fileRemoval = RecordingFileManager(path: file.path)
        try EagleLocalFileChanges.remove(at: file.path, fileManager: fileRemoval, systemMajorVersion: 16)
        precondition(fileRemoval.operations == ["attributes", "remove"])
        expectImmutableOnly(fileRemoval)
        precondition(!fm.fileExists(atPath: file.path))
        try expectNeighbor()

        let folder = root.appendingPathComponent("delete-folder", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("selected folder content".utf8).write(to: folder.appendingPathComponent("nested.txt"))
        let folderRemoval = RecordingFileManager(path: folder.path)
        try EagleLocalFileChanges.remove(at: folder.path, fileManager: folderRemoval, systemMajorVersion: 27)
        precondition(folderRemoval.operations == ["remove"] && folderRemoval.updates.isEmpty)
        precondition(!fm.fileExists(atPath: folder.path))
        try expectNeighbor()

        let blocked = root.appendingPathComponent("blocked.txt")
        let blockedBytes = Data("must survive the failed removal".utf8)
        try blockedBytes.write(to: blocked)
        let removeError = NSError(domain: "EagleRemovalFixture", code: 93, userInfo: [
            NSLocalizedDescriptionKey: "Simulated removal failure",
            NSFilePathErrorKey: blocked.path,
        ])
        let bothFail = RecordingFileManager(path: blocked.path, attributeError: flagError, removalError: removeError)
        let received = captureFailure {
            try EagleLocalFileChanges.remove(at: blocked.path, fileManager: bothFail, systemMajorVersion: 16)
        }
        precondition(received.domain == removeError.domain && received.code == removeError.code)
        precondition(received.localizedDescription == removeError.localizedDescription)
        precondition(received.userInfo[NSFilePathErrorKey] as? String == blocked.path)
        precondition(bothFail.operations == ["attributes", "remove"])
        expectImmutableOnly(bothFail)
        let remainingBytes = try Data(contentsOf: blocked)
        precondition(remainingBytes == blockedBytes)
        try expectNeighbor()

        let cleanupAfterFailure = RecordingFileManager(path: blocked.path, attributeError: flagError)
        try EagleLocalFileChanges.remove(at: blocked.path, fileManager: cleanupAfterFailure, systemMajorVersion: 16)
        precondition(cleanupAfterFailure.operations == ["attributes", "remove"])
        expectImmutableOnly(cleanupAfterFailure)
        precondition(!fm.fileExists(atPath: blocked.path))
        try expectNeighbor()

        let missing = root.appendingPathComponent("missing.txt")
        let baseline = captureFailure { try fm.removeItem(atPath: missing.path) }
        let missingRemoval = RecordingFileManager(path: missing.path)
        let missingError = captureFailure {
            try EagleLocalFileChanges.remove(at: missing.path, fileManager: missingRemoval, systemMajorVersion: 16)
        }
        precondition(missingError.domain == baseline.domain && missingError.code == baseline.code)
        precondition(missingRemoval.operations == ["attributes", "remove"])
        expectImmutableOnly(missingRemoval)
        try expectNeighbor()

        let defaults = root.appendingPathComponent("default-removal.txt")
        try Data("default route".utf8).write(to: defaults)
        try EagleLocalFileChanges.remove(at: defaults.path)
        precondition(!fm.fileExists(atPath: defaults.path))
        try expectNeighbor()
        let remaining = try fm.contentsOfDirectory(atPath: root.path)
        precondition(remaining == [neighbor.lastPathComponent])

        print("PASS: iOS 16 immutable-only policy, other-version no-op, cleanup failure tolerance, removal order and errors; selected scratch targets deleted and neighbor preserved")
    }
}
