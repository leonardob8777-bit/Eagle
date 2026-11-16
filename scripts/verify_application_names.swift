import Foundation

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let bundles = root.appendingPathComponent("Bundles")
        try fm.createDirectory(at: bundles, withIntermediateDirectories: true)

        func writePlist(_ object: Any, at url: URL, format: PropertyListSerialization.PropertyListFormat = .xml) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: object, format: format, options: 0)
            try data.write(to: url)
        }
        func makeBundle(_ container: String, app: String = "Fixture.app", object: Any?, raw: Data? = nil,
                        format: PropertyListSerialization.PropertyListFormat = .xml) throws -> URL {
            let directory = bundles.appendingPathComponent(container)
            let package = directory.appendingPathComponent(app)
            try fm.createDirectory(at: package, withIntermediateDirectories: true)
            let info = package.appendingPathComponent("Info.plist")
            if let object { try writePlist(object, at: info, format: format) }
            if let raw { try raw.write(to: info) }
            return directory
        }
        var nameChecks = 0
        func compareName(_ directory: URL, expected: String?) {
            let reference = ReferenceApplicationNames.bundleappname(at: directory.path)
            let actual = EagleApplicationNames.bundleName(at: directory.path)
            precondition(actual == reference && actual == expected, directory.lastPathComponent)
            nameChecks += 1
        }

        let samples: [(String, [String: Any], String?, String?)] = [
            ("display", ["CFBundleIdentifier": "id.display", "CFBundleDisplayName": "Display", "CFBundleName": "Name", "CFBundleExecutable": "Exec"], "Display", "Display"),
            ("name", ["CFBundleIdentifier": "id.name", "CFBundleName": "Bundle Name", "CFBundleExecutable": "Exec"], "Bundle Name", "Bundle Name"),
            ("exec", ["CFBundleIdentifier": "id.exec", "CFBundleExecutable": "Executable"], "Executable", "Executable"),
            ("id-only", ["CFBundleIdentifier": "id.only"], nil, "id.only"),
            ("wrong-display", ["CFBundleIdentifier": "id.wrong", "CFBundleDisplayName": 17, "CFBundleName": "Fallback"], "Fallback", "Fallback"),
            ("empty-display", ["CFBundleIdentifier": "id.empty", "CFBundleDisplayName": "", "CFBundleName": "Unused"], "", ""),
            ("no-id", ["CFBundleDisplayName": "No ID"], "No ID", nil),
            ("wrong-id", ["CFBundleIdentifier": 7, "CFBundleName": "Wrong ID"], "Wrong ID", nil),
            ("empty-id", ["CFBundleIdentifier": ""], nil, ""),
            ("empty-dictionary", [:], nil, nil),
            ("unicode-🦅", ["CFBundleIdentifier": "id.unicode", "CFBundleDisplayName": "Águila 日本語 🦅"], "Águila 日本語 🦅", "Águila 日本語 🦅"),
        ]
        var expectedCache: [String: String] = [:]
        for (index, sample) in samples.enumerated() {
            let (folder, object, expectedName, cachedName) = sample
            let directory = try makeBundle(folder, object: object, format: index.isMultiple(of: 2) ? .binary : .xml)
            compareName(directory, expected: expectedName)
            if let identifier = object["CFBundleIdentifier"] as? String, let cachedName {
                expectedCache[identifier] = cachedName
            }
        }
        let missingPlist = try makeBundle("missing-plist", object: nil)
        let corruptPlist = try makeBundle("corrupt-plist", object: nil, raw: Data("not a plist".utf8))
        let arrayPlist = try makeBundle("array-plist", object: ["not", "a", "dictionary"])
        let wrongCase = try makeBundle("wrong-case", app: "Fixture.APP", object: ["CFBundleIdentifier": "id.uppercase", "CFBundleDisplayName": "Ignored"])
        for directory in [missingPlist, corruptPlist, arrayPlist, wrongCase, bundles.appendingPathComponent("missing-container")] {
            compareName(directory, expected: nil)
        }
        let fileContainer = bundles.appendingPathComponent("regular-file")
        try Data("not a directory".utf8).write(to: fileContainer)
        compareName(fileContainer, expected: nil)

        let cache = EagleApplicationNames.cache(bundleDirectory: bundles.path)
        let referenceCache = ReferenceApplicationNames.appnamecache(bundleDirectory: bundles.path)
        precondition(cache == referenceCache && cache == expectedCache)
        precondition(EagleApplicationNames.cache(bundleDirectory: fileContainer.path).isEmpty)
        precondition(EagleApplicationNames.cache(bundleDirectory: bundles.appendingPathComponent("absent").path).isEmpty)

        // A readable dictionary with no name ends bundleName's search; cache
        // skips dictionaries without an ID and keeps searching for a valid app.
        let multiple = try makeBundle("multiple", app: "First.app", object: [:])
        _ = try makeBundle("multiple", app: "Second.app", object: ["CFBundleIdentifier": "id.multiple", "CFBundleDisplayName": "Second"])
        let entries = try fm.contentsOfDirectory(atPath: multiple.path).filter { $0.hasSuffix(".app") }
        precondition(entries.count == 2)
        compareName(multiple, expected: entries.first == "First.app" ? nil : "Second")
        let cacheWithMultiple = EagleApplicationNames.cache(bundleDirectory: bundles.path)
        precondition(cacheWithMultiple == ReferenceApplicationNames.appnamecache(bundleDirectory: bundles.path))
        precondition(cacheWithMultiple["id.multiple"] == "Second")

        // A corrupt first plist is skipped, while case matching stays exact.
        let skipInvalid = try makeBundle("skip-invalid", app: "Broken.app", object: nil, raw: Data("broken".utf8))
        _ = try makeBundle("skip-invalid", app: "Valid.app", object: ["CFBundleIdentifier": "id.valid-after-invalid", "CFBundleDisplayName": "Valid"])
        compareName(skipInvalid, expected: "Valid")
        // The filesystem order is preserved for duplicate bundle identifiers.
        _ = try makeBundle("duplicate-one", object: ["CFBundleIdentifier": "id.duplicate", "CFBundleDisplayName": "One"])
        _ = try makeBundle("duplicate-two", object: ["CFBundleIdentifier": "id.duplicate", "CFBundleDisplayName": "Two"])
        precondition(EagleApplicationNames.cache(bundleDirectory: bundles.path) == ReferenceApplicationNames.appnamecache(bundleDirectory: bundles.path))

        let metadataRoot = root.appendingPathComponent("Metadata")
        try fm.createDirectory(at: metadataRoot, withIntermediateDirectories: true)
        let metadataCases: [(String, Any?, Data?, String?)] = [
            ("valid", ["MCMMetadataIdentifier": "id.container"], nil, "id.container"),
            ("unicode", ["MCMMetadataIdentifier": "id.Águila.🦅"], nil, "id.Águila.🦅"),
            ("empty", ["MCMMetadataIdentifier": ""], nil, ""),
            ("wrong-type", ["MCMMetadataIdentifier": 42], nil, nil),
            ("missing-key", ["other": "value"], nil, nil),
            ("array", ["value"], nil, nil),
            ("corrupt", nil, Data("not a property list".utf8), nil),
            ("missing", nil, nil, nil),
        ]
        for (index, sample) in metadataCases.enumerated() {
            let (name, object, raw, expected) = sample
            let directory = metadataRoot.appendingPathComponent(name)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            if let object { try writePlist(object, at: file, format: index.isMultiple(of: 2) ? .binary : .xml) }
            if let raw { try raw.write(to: file) }
            let reference = ReferenceApplicationNames.bundleidforcontainer(at: directory.path)
            let actual = EagleApplicationNames.containerIdentifier(at: directory.path)
            precondition(actual == reference && actual == expected, name)
        }
        print("PASS: \(nameChecks) bundle-name cases, 8 metadata cases and cache fallback/ordering match da1fa69 using temporary XML/binary plists; no device access")
    }
}
