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
        print("PASS: \(searchCases.count) searches and \(copyCases.count) copy names match bb0ecc3; symlink target is not traversed and existing files are preserved")
        print("PASS: create and rename normalize \(proposedNames.count) valid names and reject \(invalidNames.count) invalid names with matching messages; unchanged rename is a no-op")
    }
}
