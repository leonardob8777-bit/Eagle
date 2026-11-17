import Foundation

typealias santanderitem = EagleFileItem

@MainActor enum ListingFixture {
    static var rawMode = ""
    static var bundleRoots: [String] = []
    static var names: [String: String] = [:]
    static var calls: [String] = []

    static func appnamecache() -> [String: String] {
        calls.append("names")
        return names
    }
    static func bundleappname(at path: String) -> String? {
        calls.append("bundle:\(path)")
        return EagleApplicationNames.bundleName(at: path)
    }
    static func bundleidforcontainer(at path: String) -> String? {
        calls.append("container:\(path)")
        return EagleApplicationNames.containerIdentifier(at: path)
    }
}

@MainActor enum ReferenceListing {
    static func appnamecache() -> [String: String] { ListingFixture.appnamecache() }
    static func bundleappname(at path: String) -> String? { ListingFixture.bundleappname(at: path) }
    static func bundleidforcontainer(at path: String) -> String? { ListingFixture.bundleidforcontainer(at: path) }
}

@MainActor enum CurrentListing {
    static func listsbx(item: EagleFileItem) -> EagleDirectoryListing {
        EagleSandboxDirectoryListing.list(
            item: item,
            displayMode: { EagleFileManagerAppsDisplayMode(rawValue: ListingFixture.rawMode) ?? .appName },
            applicationNames: { ListingFixture.appnamecache() },
            applicationName: { ListingFixture.bundleappname(at: $0) },
            containerIdentifier: { ListingFixture.bundleidforcontainer(at: $0) },
            bundleDirectories: ListingFixture.bundleRoots
        )
    }
}

// Exercise explicit Foundation errors without relying on host account permissions.
nonisolated final class ListingFailure: FileManager, @unchecked Sendable {
    let failure: NSError
    let readable: Bool
    init(code: Int, readable: Bool = true) {
        failure = NSError(domain: NSCocoaErrorDomain, code: code)
        self.readable = readable
        super.init()
    }
    override func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        isDirectory?.pointee = true
        return true
    }
    override func isReadableFile(atPath path: String) -> Bool { readable }
    override func contentsOfDirectory(atPath path: String) throws -> [String] { throw failure }
}

@main struct Checks {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        func directory(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func plist(_ path: URL, _ values: [String: Any]) throws {
            try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: path)
        }
        let ordinary = try directory("data")
        let named = try directory("data/NAMED")
        let fallback = try directory("data/FALLBACK")
        _ = try directory("data/ORDINARY")
        let corrupt = try directory("data/CORRUPT")
        try Data("broken".utf8).write(to: corrupt.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"))
        try plist(named.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"), ["MCMMetadataIdentifier": "org.eagle.named"])
        try plist(fallback.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"), ["MCMMetadataIdentifier": "org.eagle.unknown"])
        let file = ordinary.appendingPathComponent("Unicode 🦅.txt")
        try Data("contents".utf8).write(to: file)
        try Data().write(to: ordinary.appendingPathComponent(".hidden"))
        let bundles = try directory("bundles")
        let aliasBundles = try directory("alias-bundles")
        _ = try directory("bundles/BROKEN")
        let app = try directory("bundles/GOOD/Sample.app")
        try plist(app.appendingPathComponent("Info.plist"), ["CFBundleDisplayName": "Eagle 🦅"])
        let alternate = try directory("alias-bundles/EXEC/Second.app")
        try plist(alternate.appendingPathComponent("Info.plist"), ["CFBundleExecutable": "Executable"])
        let empty = try directory("empty")
        ListingFixture.bundleRoots = [bundles.path, aliasBundles.path]
        ListingFixture.names = ["org.eagle.named": "Named app"]

        var cases = 0
        for mode in ["UUID", "Bundle ID", "App Name", "", "unknown-mode"] {
            ListingFixture.rawMode = mode
            for path in [ordinary.path, bundles.path, aliasBundles.path, empty.path, file.path, root.appendingPathComponent("missing").path] {
                let item = EagleFileItem(path: path, isdir: true)
                ListingFixture.calls = []
                let expected = ReferenceListing.listsbx(item: item)
                let calls = ListingFixture.calls
                ListingFixture.calls = []
                let actual = CurrentListing.listsbx(item: item)
                precondition(actual.items == expected.items && actual.empty == expected.empty)
                precondition(ListingFixture.calls == calls)
                if path == ordinary.path {
                    let records = Dictionary(uniqueKeysWithValues: actual.items.map { ($0.name, $0) })
                    precondition(records["Unicode 🦅.txt"]?.display == "Unicode 🦅.txt" && records[".hidden"] != nil)
                    if mode == "UUID" {
                        precondition(records["NAMED"]?.display == "NAMED" && ListingFixture.calls.isEmpty)
                    } else if mode == "Bundle ID" {
                        precondition(records["NAMED"]?.display == "org.eagle.named" && records["NAMED"]?.isApp == false)
                    } else {
                        precondition(records["NAMED"]?.display == "Named app" && records["NAMED"]?.appUDID == "NAMED")
                        precondition(records["FALLBACK"]?.display == "org.eagle.unknown")
                    }
                }
                if path == bundles.path && !["UUID", "Bundle ID"].contains(mode) {
                    let records = Dictionary(uniqueKeysWithValues: actual.items.map { ($0.name, $0) })
                    precondition(records["GOOD"]?.display == "Eagle 🦅" && records["GOOD"]?.isApp == true)
                    precondition(records["BROKEN"]?.display == "BROKEN" && records["BROKEN"]?.isApp == true)
                }
                cases += 1
            }
        }

        var dependencyCalls = 0
        let item = EagleFileItem(path: ordinary.path, isdir: true)
        for manager in [ListingFailure(code: NSFileReadNoPermissionError, readable: false),
            ListingFailure(code: NSFileReadNoPermissionError), ListingFailure(code: NSFileReadUnknownError)] {
            let result = EagleSandboxDirectoryListing.list(
                item: item, displayMode: { dependencyCalls += 1; return .appName },
                applicationNames: { dependencyCalls += 1; return [:] },
                applicationName: { _ in dependencyCalls += 1; return nil },
                containerIdentifier: { _ in dependencyCalls += 1; return nil }, fileManager: manager
            )
            precondition(result.items.isEmpty && dependencyCalls == 0)
            if manager.failure.code == NSFileReadNoPermissionError {
                precondition(result.empty == "Cannot list directory (missing permissions).")
            } else {
                precondition(result.empty == "Unable to list directory: \(manager.failure.localizedDescription)")
            }
        }
        print("PASS: \(cases) directory listings match reference including preference fallback and metadata callbacks; missing/read errors preserve messages; scratch directories and simulated Foundation errors")
    }
}
