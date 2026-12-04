import Foundation

// A direct listing must not touch the app's alternative access adapter.
nonisolated struct EagleFileManagerAccess {
    static let live = Self()
    var isVFSReady: Bool { fatalError("Unexpected app access") }
    func list(at path: String) -> [(name: String, isDir: Bool)]? {
        fatalError("Unexpected app access at \(path)")
    }
}

nonisolated struct InjectedDirectoryEngine: EagleVFSReadAccess {
    func listDirectory(path: String) -> EagleVFSListResult {
        precondition(path == "/parent")
        return .listed([
            EagleVFSDirectoryEntry(name: "injected.txt", isDirectory: false),
            EagleVFSDirectoryEntry(name: "subfolder", isDirectory: true),
        ])
    }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { nil }
    func fileSize(path: String) -> Int64 { -1 }
}

@main struct Checks {
    static func main() throws {
        let directory = EagleFileItem(path: "/parent", isdir: true)
        let file = EagleFileItem(path: "/parent/file.txt", isdir: false)
        let sandboxItems = [EagleFileItem(
            path: "/parent/application", isdir: true, display: "Example", isApp: true, appUDID: "application"
        )]
        let entries: [(name: String, isDir: Bool)] = [("Café.txt", false), ("folder", true)]
        let scenarios: [(EagleFileItem, Bool, Bool, [(name: String, isDir: Bool)]?, [String], [EagleFileItem], String?)] = [
            (file, true, true, entries, [], [], "Not a directory."),
            (file, false, true, entries, [], [], "Not a directory."),
            (directory, true, false, nil, ["direct:/parent"], sandboxItems, nil),
            (directory, false, false, entries, ["ready"], [], "VFS not ready."),
            (directory, false, true, nil, ["ready", "list:/parent"], [], "Unable to list directory."),
            (directory, false, true, [], ["ready", "list:/parent"], [], "Directory is empty."),
            (directory, false, true, entries, ["ready", "list:/parent"], [
                EagleFileItem(path: "/parent/Café.txt", isdir: false),
                EagleFileItem(path: "/parent/folder", isdir: true),
            ], nil),
            (EagleFileItem(path: "/", isdir: true), false, true, entries, ["ready", "list:/"], [
                EagleFileItem(path: "/Café.txt", isdir: false),
                EagleFileItem(path: "/folder", isdir: true),
            ], nil),
        ]
        for (item, readsDirectly, ready, entries, expectedCalls, items, empty) in scenarios {
            var calls: [String] = []
            let result = EagleDirectoryListingSource.list(
                item: item,
                readsSandbox: readsDirectly,
                listSandbox: { requested in
                    precondition(requested == item)
                    calls.append("direct:" + requested.path)
                    return EagleDirectoryListing(items: sandboxItems, empty: nil)
                },
                isVFSReady: {
                    calls.append("ready")
                    return ready
                },
                listVFS: { path in
                    calls.append("list:" + path)
                    return entries
                }
            )
            precondition(calls == expectedCalls, "\(calls) instead of \(expectedCalls)")
            precondition(result.items == items && result.empty == empty)
        }

        let injected = EagleDirectoryListingSource.browser(
            item: directory, readsSandbox: false,
            snapshot: EagleFileBrowserReadSnapshot(engine: InjectedDirectoryEngine(), isVFSReady: true)
        )
        precondition(injected.items == [
            EagleFileItem(path: "/parent/injected.txt", isdir: false),
            EagleFileItem(path: "/parent/subfolder", isdir: true),
        ] && injected.empty == nil)

        let scratch = URL(fileURLWithPath: CommandLine.arguments[1])
            .appendingPathComponent("direct", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        let child = scratch.appendingPathComponent("file.txt")
        try Data("contents".utf8).write(to: child)
        let container = scratch.appendingPathComponent("container", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: false)
        let identifier = "test.eagle.example"
        let metadata = try PropertyListSerialization.data(
            fromPropertyList: ["MCMMetadataIdentifier": identifier], format: .binary, options: 0
        )
        try metadata.write(to: container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"))
        let mode = CommandLine.arguments[2]
        precondition(UserDefaults.standard.string(forKey: "selectedFMAppsDisplayMode") == mode)
        let listed = EagleDirectoryListingSource.live(
            item: EagleFileItem(path: scratch.path, isdir: true), readsSandbox: true
        )
        precondition(Set(listed.items) == [
            EagleFileItem(path: child.path, isdir: false),
            EagleFileItem(path: container.path, isdir: true, display: mode == "Bundle ID" ? identifier : "container"),
        ] && listed.empty == nil)
        let missing = EagleDirectoryListingSource.live(
            item: EagleFileItem(path: child.path, isdir: true), readsSandbox: true
        )
        precondition(missing.items.isEmpty && missing.empty == "Directory no longer exists.")
        print("PASS: \(scenarios.count) directory routes, lazy readiness and callbacks, preserved results and paths; live \(mode) preference uses only the scratch directory")
    }
}
