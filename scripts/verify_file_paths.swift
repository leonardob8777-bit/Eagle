import Foundation

typealias santanderitem = EagleFileItem

@main struct Checks {
    static func main() throws {
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let search = scratch.appendingPathComponent("Search", isDirectory: true)
        let names = scratch.appendingPathComponent("Copies", isDirectory: true)
        let sibling = scratch.appendingPathComponent("Sibling", isDirectory: true)
        let nested = search.appendingPathComponent("Matched Folder", isDirectory: true)
        for directory in [nested, names, sibling] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for (directory, name) in [
            (search, "Match.txt"), (search, ".HiddenCue.txt"), (search, "Café.txt"),
            (nested, "child.txt"), (sibling, "TargetMarker.txt"),
        ] {
            try Data(name.utf8).write(to: directory.appendingPathComponent(name))
        }
        try fm.createSymbolicLink(
            at: search.appendingPathComponent("Linked Folder"), withDestinationURL: sibling
        )

        let searchCases: [(URL, String, Set<String>)] = [
            (search, "mAtCh", ["Matched Folder", "child.txt", "Match.txt"]),
            (search, "CAFÉ", ["Café.txt"]),
            (search, "hiddencue", [".HiddenCue.txt"]),
            (search, "SEARCH", ["Matched Folder", "child.txt", "Match.txt", ".HiddenCue.txt", "Café.txt", "Linked Folder"]),
            (search, "linked", ["Linked Folder"]),
            (search, "targetmarker", []),
            (search.appendingPathComponent("Missing"), "match", []),
        ]
        for (root, query, expected) in searchCases {
            let selected = EagleFilePaths.recursiveSearch(root: root.path, query: query)
            precondition(selected == ReferenceFilePaths.recsearchsbx(root: root.path, query: query), query)
            precondition(Set(selected.map(\.name)) == expected, query)
            if query == "mAtCh" {
                precondition(selected.first { $0.name == "Matched Folder" }?.isdir == true)
                precondition(selected.first { $0.name == "child.txt" }?.isdir == false)
            }
        }

        let files = ["archive.tar.gz", "archive.tar copy.gz", "archive.tar copy 2.gz",
                     "Notes", "Notes copy", ".config", "Café.txt", "Café copy.txt"]
        for name in files {
            try Data(name.utf8).write(to: names.appendingPathComponent(name))
        }
        try fm.createDirectory(at: names.appendingPathComponent("Folder"), withIntermediateDirectories: false)
        let copyCases = [
            ("New.txt", "New.txt"), ("archive.tar.gz", "archive.tar copy 3.gz"),
            ("Notes", "Notes copy 2"), (".config", ".config copy"),
            ("Café.txt", "Café copy 2.txt"), ("Folder", "Folder copy"),
        ]
        for (name, expected) in copyCases {
            let base = names.appendingPathComponent(name).path
            let chosen = EagleFilePaths.availableCopyPath(base: base)
            precondition(chosen == ReferenceFilePaths.uniquepath(base: base), name)
            precondition(chosen == names.appendingPathComponent(expected).path, name)
            precondition(!fm.fileExists(atPath: chosen), "Naming must not create a file")
        }

        let source = EagleFileItem(path: names.appendingPathComponent("Notes").path, isdir: false)
        let proposedNames = [("\n  Résumé.txt \t", "Résumé.txt"), ("  .hidden  ", ".hidden")]
        for (input, expected) in proposedNames {
            let expectedPath = names.appendingPathComponent(expected).path
            let creation = try EagleFilePaths.newItemPath(name: input, in: names.path)
            let rename = try EagleFilePaths.renamePath(item: source, to: input)
            precondition(creation == expectedPath && rename == expectedPath, input)
            precondition(!fm.fileExists(atPath: expectedPath), "Planning must not create an item")
        }
        let unchanged = try EagleFilePaths.renamePath(item: source, to: "\tNotes \n")
        precondition(unchanged == nil, "Renaming to the current name must be a no-op")

        func expectError(_ message: String, operation: () throws -> Void) {
            do {
                try operation()
                preconditionFailure("Expected naming error: \(message)")
            } catch {
                precondition(error.localizedDescription == message, error.localizedDescription)
            }
        }
        let invalidNames = [
            (" \n\t", "Name cannot be empty."),
            ("sub/item", "Name cannot contain '/'."),
            ("Café.txt", "A file with that name already exists."),
            ("Folder", "A file with that name already exists."),
        ]
        for (name, message) in invalidNames {
            expectError(message) { _ = try EagleFilePaths.newItemPath(name: name, in: names.path) }
            expectError(message) { _ = try EagleFilePaths.renamePath(item: source, to: name) }
        }
        let entries = try fm.contentsOfDirectory(atPath: names.path)
        precondition(Set(entries) == Set(files + ["Folder"]))
        for name in files {
            let bytes = try Data(contentsOf: names.appendingPathComponent(name))
            precondition(bytes == Data(name.utf8))
        }
        try verifyPasteAndReplace(in: scratch)
        print("PASS: \(searchCases.count) searches and \(copyCases.count) copy names match the local reference; symlink target is not traversed and existing files are preserved")
        print("PASS: create and rename normalize \(proposedNames.count) valid names and reject \(invalidNames.count) invalid names with matching messages; unchanged rename is a no-op")
    }

    private static func verifyPasteAndReplace(in scratch: URL) throws {
        let fm = FileManager.default
        let workspace = scratch.appendingPathComponent("CopySafety", isDirectory: true)
        let sourceDirectory = workspace.appendingPathComponent("Source", isDirectory: true)
        let nested = sourceDirectory.appendingPathComponent("Nested", isDirectory: true)
        let targetDirectory = workspace.appendingPathComponent("SourceBackup", isDirectory: true)
        for directory in [nested, targetDirectory] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let source = nested.appendingPathComponent("Report.txt")
        let collision = nested.appendingPathComponent("Report copy.txt")
        let target = targetDirectory.appendingPathComponent("Report.txt")
        let sourceBytes = Data("source".utf8)
        let collisionBytes = Data("numbered copy".utf8)
        let targetBytes = Data("untouched target".utf8)
        let files = [(source, sourceBytes), (collision, collisionBytes), (target, targetBytes)]
        for (url, bytes) in files { try bytes.write(to: url) }

        let fileAlias = workspace.appendingPathComponent("FileAlias.txt")
        let directoryAlias = workspace.appendingPathComponent("FolderAlias", isDirectory: true)
        let containedLink = nested.appendingPathComponent("InsideLink.txt")
        try fm.createSymbolicLink(at: fileAlias, withDestinationURL: source)
        try fm.createSymbolicLink(at: directoryAlias, withDestinationURL: nested)
        try fm.createSymbolicLink(at: containedLink, withDestinationURL: target)
        let before = Set(try fm.subpathsOfDirectory(atPath: workspace.path))
        let file = EagleFileClipboardItem(path: source.path, isdir: false, name: source.lastPathComponent)
        let folder = EagleFileClipboardItem(
            path: sourceDirectory.path, isdir: true, name: sourceDirectory.lastPathComponent
        )
        let missing = EagleFileClipboardItem(
            path: nested.appendingPathComponent("Missing.txt").path,
            isdir: false, name: "Missing.txt"
        )
        let link = EagleFileClipboardItem(path: containedLink.path, isdir: false, name: containedLink.lastPathComponent)

        let ordinaryPaste = try EagleFilePaths.pastePath(item: file, in: nested.path, replacing: false)
        let pasteWithReplacement = try EagleFilePaths.pastePath(
            item: file, in: targetDirectory.path, replacing: true
        )
        let fileReplacement = try EagleFilePaths.replacementPath(item: file, at: target.path)
        let folderPaste = try EagleFilePaths.pastePath(item: folder, in: targetDirectory.path, replacing: false)
        precondition(ordinaryPaste == nested.appendingPathComponent("Report copy 2.txt").path)
        precondition(pasteWithReplacement == target.path && fileReplacement == target.path)
        precondition(folderPaste == targetDirectory.appendingPathComponent("Source").path)

        func expectRejected(_ message: String? = nil, _ operation: () throws -> String) {
            do {
                _ = try operation()
                preconditionFailure("Expected the copy plan to be rejected")
            } catch {
                if let message {
                    precondition(error.localizedDescription == message, error.localizedDescription)
                }
            }
        }

        let sameItem = "Source and destination are the same item."
        expectRejected(sameItem) { try EagleFilePaths.pastePath(item: file, in: nested.path, replacing: true) }
        expectRejected(sameItem) { try EagleFilePaths.replacementPath(item: file, at: source.path) }
        expectRejected(sameItem) { try EagleFilePaths.replacementPath(item: file, at: fileAlias.path) }
        expectRejected(sameItem) { try EagleFilePaths.pastePath(item: file, in: directoryAlias.path, replacing: true) }
        expectRejected("Cannot paste a folder into itself.") {
            try EagleFilePaths.pastePath(item: folder, in: directoryAlias.path, replacing: false)
        }
        expectRejected("Cannot replace with a folder into itself.") {
            try EagleFilePaths.replacementPath(item: folder, at: nested.path)
        }
        expectRejected("The destination folder contains the original item.") {
            try EagleFilePaths.replacementPath(item: file, at: sourceDirectory.path)
        }
        expectRejected("The destination folder contains the original item.") {
            try EagleFilePaths.replacementPath(item: link, at: sourceDirectory.path)
        }
        expectRejected { try EagleFilePaths.pastePath(item: missing, in: targetDirectory.path, replacing: true) }
        expectRejected { try EagleFilePaths.replacementPath(item: missing, at: target.path) }

        let after = Set(try fm.subpathsOfDirectory(atPath: workspace.path))
        precondition(after == before, "Planning must preserve the directory tree")
        for (url, expected) in files {
            let actual = try Data(contentsOf: url)
            precondition(actual == expected, "Planning must preserve \(url.lastPathComponent)")
        }
        let linkDestination = try fm.destinationOfSymbolicLink(atPath: containedLink.path)
        precondition(linkDestination == target.path, "Planning must preserve the original link")
        print("PASS: 4 permitted copy plans and 10 refusals preserve scratch paths, bytes and link target")
    }
}
