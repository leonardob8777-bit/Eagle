import Foundation

// Insert a competing file immediately before the production publish call.
nonisolated final class PublicationCollision: FileManager, @unchecked Sendable {
    let expectedTarget: URL
    let draftBytes: Data
    let competingBytes: Data

    init(target: URL, draftBytes: Data, competingBytes: Data) {
        expectedTarget = target
        self.draftBytes = draftBytes
        self.competingBytes = competingBytes
        super.init()
    }

    override func moveItem(at source: URL, to destination: URL) throws {
        precondition(destination.path == expectedTarget.path)
        precondition(source.lastPathComponent == "file")
        let staging = source.deletingLastPathComponent()
        precondition(staging.lastPathComponent.hasPrefix(".eagle-create-"))
        precondition(staging.deletingLastPathComponent().path == destination.deletingLastPathComponent().path)
        let staged = try Data(contentsOf: source)
        precondition(staged == draftBytes)
        try competingBytes.write(to: destination, options: .withoutOverwriting)
        try super.moveItem(at: source, to: destination)
    }
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let foreignStaging = root.appendingPathComponent(".eagle-create-unrelated", isDirectory: true)
        try fm.createDirectory(at: foreignStaging, withIntermediateDirectories: false)
        let sentinel = foreignStaging.appendingPathComponent("sentinel")
        let original = Data("existing content".utf8)
        try original.write(to: sentinel)

        func expectBytes(_ bytes: Data, at url: URL) throws {
            let contents = try Data(contentsOf: url)
            precondition(contents == bytes, "Unexpected content at \(url.lastPathComponent)")
        }

        func expectOwnedStagingCleaned() throws {
            let entries = try fm.contentsOfDirectory(atPath: root.path)
            let staging = entries.filter { $0.hasPrefix(".eagle-create-") }
            precondition(staging == [foreignStaging.lastPathComponent], "Owned staging leaked or unrelated staging was removed")
            try expectBytes(original, at: sentinel)
        }

        func expectFailure(_ action: () throws -> Void, check: (Error) -> Void) {
            do {
                try action()
            } catch {
                check(error)
                return
            }
            preconditionFailure("Expected the operation to fail")
        }

        let folderName = "Álbum 🦅"
        let folder = root.appendingPathComponent(folderName, isDirectory: true)
        try EagleLocalFileChanges.createFolder(name: " \(folderName)\n", in: root.path)
        var isDirectory = ObjCBool(false)
        precondition(fm.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        let folderContent = folder.appendingPathComponent("keep.txt")
        try original.write(to: folderContent)
        let duplicateName = "A file with that name already exists."
        expectFailure({
            try EagleLocalFileChanges.createFolder(name: folderName, in: root.path)
        }, check: { precondition($0.localizedDescription == duplicateName) })
        try expectBytes(original, at: folderContent)

        let fileName = "Notas — café.txt"
        let file = root.appendingPathComponent(fileName)
        let text = "Primera línea\n秋 🦅\n"
        let textBytes = Data(text.utf8)
        try EagleLocalFileChanges.createFile(name: " \(fileName) ", in: root.path, text: text)
        try expectBytes(textBytes, at: file)
        let empty = root.appendingPathComponent(".empty")
        try EagleLocalFileChanges.createFile(name: empty.lastPathComponent, in: root.path, text: "")
        try expectBytes(Data(), at: empty)
        expectFailure({
            try EagleLocalFileChanges.createFile(name: fileName, in: root.path, text: "must not overwrite")
        }, check: { precondition($0.localizedDescription == duplicateName) })
        try expectBytes(textBytes, at: file)
        try expectOwnedStagingCleaned()

        let item = EagleFileItem(path: file.path, isdir: false)
        let renamed = root.appendingPathComponent("Renombrado 🦅.txt")
        var prepared: [String] = []
        let didRename = try EagleLocalFileChanges.rename(item: item, to: " \(renamed.lastPathComponent) ") {
            prepared.append($0)
        }
        precondition(didRename && prepared == [file.path] && !fm.fileExists(atPath: file.path))
        try expectBytes(textBytes, at: renamed)
        let renamedItem = EagleFileItem(path: renamed.path, isdir: false)
        let unchanged = try EagleLocalFileChanges.rename(item: renamedItem, to: " \(renamed.lastPathComponent)\n") { _ in
            preconditionFailure("A no-op rename called its prepare hook")
        }
        precondition(!unchanged)
        expectFailure({
            _ = try EagleLocalFileChanges.rename(item: renamedItem, to: empty.lastPathComponent) { _ in
                preconditionFailure("A duplicate rename called its prepare hook")
            }
        }, check: { precondition($0.localizedDescription == duplicateName) })
        try expectBytes(textBytes, at: renamed)
        try expectBytes(Data(), at: empty)

        let contested = root.appendingPathComponent("occupied-at-publication.txt")
        let competitor = Data("another writer's file".utf8)
        let fileManager = PublicationCollision(target: contested, draftBytes: textBytes, competingBytes: competitor)
        expectFailure({
            try EagleLocalFileChanges.createFile(
                name: contested.lastPathComponent, in: root.path, text: text, fileManager: fileManager
            )
        }, check: { precondition(($0 as NSError).code == NSFileWriteFileExistsError) })
        try expectBytes(competitor, at: contested)
        try expectBytes(textBytes, at: renamed)
        try expectOwnedStagingCleaned()

        print("PASS: 9 scratch cases for folder/file creation, duplicate names, rename validation and late collision; originals and unrelated staging preserved")
    }
}
