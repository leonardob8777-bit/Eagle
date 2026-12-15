import Combine
import Foundation

nonisolated final class MigrationFileManager: FileManager, @unchecked Sendable {
    enum LinkMode { case normal, fail, winner(Data), corruptStage }
    var linkMode = LinkMode.normal
    var denyDirectoryCreation = false
    var deniedAttributePath: String?
    var linkCalls = 0

    override func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool,
                                  attributes: [FileAttributeKey: Any]? = nil) throws {
        if denyDirectoryCreation { throw CocoaError(.fileWriteNoPermission) }
        try super.createDirectory(at: url, withIntermediateDirectories: createIntermediates, attributes: attributes)
    }
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path == deniedAttributePath { throw CocoaError(.fileReadNoPermission) }
        return try super.attributesOfItem(atPath: path)
    }
    override func linkItem(at srcURL: URL, to dstURL: URL) throws {
        linkCalls += 1
        switch linkMode {
        case .normal: break
        case .fail: throw CocoaError(.fileWriteNoPermission)
        case .winner(let bytes): try bytes.write(to: dstURL, options: .withoutOverwriting)
        case .corruptStage: try Data("corrupt-staging".utf8).write(to: srcURL)
        }
        try super.linkItem(at: srcURL, to: dstURL)
    }
}

@MainActor enum CompositionChecks {
    static let fm = FileManager.default
    static let neighborBytes = Data("keep-neighbor-東京".utf8)
    static var cases = 0
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) {
        do {
            let result = try condition()
            precondition(result, "FAIL: " + message)
        } catch {
            preconditionFailure("FAIL: \(message): \(error)")
        }
    }
    static func legacy(_ root: URL) -> URL { root.appendingPathComponent("LaraMatches/Matches.plist") }
    static func current(_ root: URL) -> URL { root.appendingPathComponent("EagleMatches/Matches.plist") }
    static func record(_ index: Int) -> EagleSavedComposition {
        EagleSavedComposition(
            id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index + 1))!,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)),
            name: "Composición \(index) · 東京", sourceKind: index.isMultiple(of: 2) ? .photo : .video,
            matchedPackID: index.isMultiple(of: 2) ? "neon" : "future-pack",
            intensityRawValue: index == 0 ? nil : (index == 1 ? "future-intensity" : "bold"),
            tones: [.init(CompleteStyleTone(red: 0.1 + Double(index), green: 0.2, blue: 0.3))],
            thumbnail: Data([0, 1, UInt8(index % 256), 255])
        )
    }
    static func encode(_ records: [EagleSavedComposition]) throws -> Data {
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        return try encoder.encode(records)
    }
    static func decode(_ url: URL) throws -> [EagleSavedComposition] {
        try PropertyListDecoder().decode([EagleSavedComposition].self, from: Data(contentsOf: url))
    }
    static func same(_ first: [EagleSavedComposition], _ second: [EagleSavedComposition]) throws -> Bool {
        let a = try PropertyListSerialization.propertyList(from: encode(first), format: nil) as! NSArray
        let b = try PropertyListSerialization.propertyList(from: encode(second), format: nil) as! NSArray
        return a.isEqual(b)
    }
    static func put(_ bytes: Data, at url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
    }
    static func seeded(_ root: URL, count: Int = 3, unknownFields: Bool = false) throws -> Data {
        var bytes = try encode((0..<count).map(record))
        if unknownFields {
            var objects = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! [[String: Any]]
            for i in objects.indices { objects[i]["futureField"] = ["unchanged": Data([2, 3, 4])] }
            bytes = try PropertyListSerialization.data(fromPropertyList: objects, format: .binary, options: 0)
        }
        try put(bytes, at: legacy(root))
        try put(neighborBytes, at: root.appendingPathComponent("neighbor.bin"))
        try put(neighborBytes, at: legacy(root).deletingLastPathComponent().appendingPathComponent("other.plist"))
        return bytes
    }
    static func preserve(_ root: URL, source: Data) throws {
        require(try Data(contentsOf: legacy(root)) == source, "legacy file changed")
        require(try Data(contentsOf: root.appendingPathComponent("neighbor.bin")) == neighborBytes, "neighbor changed")
        require(try Data(contentsOf: legacy(root).deletingLastPathComponent().appendingPathComponent("other.plist")) == neighborBytes, "legacy neighbor changed")
    }
    static func noStaging(_ root: URL) throws {
        let directory = current(root).deletingLastPathComponent()
        if fm.fileExists(atPath: directory.path) {
            require(try fm.contentsOfDirectory(atPath: directory.path).allSatisfy { $0 == "Matches.plist" }, "migration staging escaped cleanup")
        }
    }
    static func scratch(_ body: (URL) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-composition-fixture-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try body(root); cases += 1
    }
    static func throwsError(_ body: () throws -> Void) {
        do { try body(); preconditionFailure("FAIL: expected a storage error") } catch {}
    }
    static func blocked(_ store: EagleCompositionStore, expected: [EagleSavedComposition]) throws {
        throwsError { try store.save(record(20)) }
        throwsError { try store.delete(record(0)) }
        require(try same(store.matches, expected), "failed persistence published in-memory changes")
    }

    static func parityCases() throws {
        try scratch { root in
            let source = try seeded(root, count: 10, unknownFields: true)
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(try same(store.matches, (0..<10).map(record)), "migration changed order or encoded fields")
            require(try Data(contentsOf: current(root)) == source, "migration re-encoded original bytes/future fields")
            try preserve(root, source: source); try noStaging(root)
            let reloaded = EagleCompositionStore(applicationSupportDirectory: root)
            require(try same(reloaded.matches, store.matches), "migration changed on reload")
        }
        try scratch { root in
            let source = try seeded(root, count: 0)
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(try store.matches.isEmpty && Data(contentsOf: current(root)) == source,
                    "empty legacy records were not copied exactly")
            let changedLegacy = try encode([record(8)])
            try changedLegacy.write(to: legacy(root))
            require(EagleCompositionStore(applicationSupportDirectory: root).matches.isEmpty,
                    "empty migrated file allowed a later legacy selection to return")
            try preserve(root, source: changedLegacy)
        }
        try scratch { root in
            let binary = try seeded(root, unknownFields: true)
            let object = try PropertyListSerialization.propertyList(from: binary, format: nil)
            let xml = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
            try xml.write(to: legacy(root))
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(try same(store.matches, (0..<3).map(record)), "XML legacy migration changed fields")
            require(try Data(contentsOf: current(root)) == xml, "XML import lost its original format/future fields")
            try preserve(root, source: xml); try noStaging(root)
        }
        try scratch { root in
            let referenceRoot = root.appendingPathComponent("reference")
            let reference = ReferenceCompositionStore(applicationSupportDirectory: referenceRoot)
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(store.matches.isEmpty && !fm.fileExists(atPath: current(root).path), "empty initialization created a selection")
            for i in 0..<10 {
                try store.save(record(i)); try reference.save(record(i))
                require(try same(store.matches, reference.matches), "save changed frozen newest-first/eight-record behavior")
                require(try same(decode(current(root)), store.matches), "save readback differs from published matches")
            }
            try store.save(record(9)); try reference.save(record(9))
            try store.delete(record(9)); try reference.delete(record(9))
            require(try same(store.matches, reference.matches), "delete changed UUID/duplicate handling")
            require(try same(EagleCompositionStore(applicationSupportDirectory: root).matches, store.matches), "saved records failed reload")
            require(try Data(contentsOf: current(root)).starts(with: Data("bplist00".utf8)), "save changed binary plist format")
        }
    }
    static func authorityCases() throws {
        for records in [[record(9)], []] {
            try scratch { root in
                let source = try seeded(root)
                let canonical = try encode(records); try put(canonical, at: current(root))
                let store = EagleCompositionStore(applicationSupportDirectory: root)
                require(try same(store.matches, records), "existing canonical value did not win")
                require(try Data(contentsOf: current(root)) == canonical, "initialization rewrote canonical bytes")
                try preserve(root, source: source)
            }
        }
        for kind in ["corrupt", "empty-bytes", "directory", "dangling-symlink"] {
            try scratch { root in
                let source = try seeded(root)
                try fm.createDirectory(at: current(root).deletingLastPathComponent(), withIntermediateDirectories: true)
                switch kind {
                case "corrupt": try Data("invalid-canonical".utf8).write(to: current(root))
                case "empty-bytes": try Data().write(to: current(root))
                case "directory": try fm.createDirectory(at: current(root), withIntermediateDirectories: false)
                default: try fm.createSymbolicLink(at: current(root), withDestinationURL: root.appendingPathComponent("absent-target"))
                }
                let store = EagleCompositionStore(applicationSupportDirectory: root)
                require(store.matches.isEmpty, "invalid existing canonical revived legacy records")
                try blocked(store, expected: []); try preserve(root, source: source)
                if kind == "corrupt" { require(try Data(contentsOf: current(root)) == Data("invalid-canonical".utf8), "corrupt canonical was overwritten") }
                if kind == "empty-bytes" { require(try Data(contentsOf: current(root)).isEmpty, "zero-byte canonical was overwritten") }
                if kind == "directory" { require(try fm.contentsOfDirectory(atPath: current(root).path).isEmpty, "canonical directory changed") }
                if kind == "dangling-symlink" { require(try fm.destinationOfSymbolicLink(atPath: current(root).path) == root.appendingPathComponent("absent-target").path, "canonical symlink changed") }
            }
        }
        try scratch { root in
            let source = try seeded(root)
            let outside = root.appendingPathComponent("outside-composition.plist")
            let outsideBytes = try encode([record(7)])
            try outsideBytes.write(to: outside)
            try fm.createDirectory(at: current(root).deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: current(root), withDestinationURL: outside)
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(store.matches.isEmpty, "linked canonical file was read or legacy revived")
            try blocked(store, expected: [])
            require(try Data(contentsOf: outside) == outsideBytes, "linked external record changed")
            try preserve(root, source: source)
        }
        try scratch { root in
            let source = try seeded(root)
            try fm.createDirectory(at: current(root).deletingLastPathComponent(), withIntermediateDirectories: true)
            require(fm.createFile(atPath: current(root).path, contents: Data()),
                    "could not create sparse canonical fixture")
            let handle = try FileHandle(forWritingTo: current(root))
            try handle.truncate(atOffset: 64 * 1024 * 1024 + 1)
            try handle.close()
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(store.matches.isEmpty, "oversized canonical record was loaded or legacy revived")
            try blocked(store, expected: [])
            require(try fm.attributesOfItem(atPath: current(root).path)[.size] as? Int == 64 * 1024 * 1024 + 1,
                    "oversized record was changed")
            try preserve(root, source: source)
        }
        try scratch { root in
            let corrupt = Data("invalid-legacy".utf8); try put(corrupt, at: legacy(root))
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(store.matches.isEmpty && !fm.fileExists(atPath: current(root).path), "corrupt legacy was migrated")
            try blocked(store, expected: [])
            require(try Data(contentsOf: legacy(root)) == corrupt, "corrupt legacy was overwritten")
        }
    }

    static func failureCases() throws {
        for failure in ["link", "directory"] {
            try scratch { root in
                let source = try seeded(root)
                let injected = MigrationFileManager()
                if failure == "link" { injected.linkMode = .fail } else { injected.denyDirectoryCreation = true }
                let store = EagleCompositionStore(applicationSupportDirectory: root, fileManager: injected)
                require(try same(store.matches, (0..<3).map(record)), "migration failure hid valid legacy data")
                try blocked(store, expected: (0..<3).map(record))
                require(!fm.fileExists(atPath: current(root).path), "failed migration published canonical data")
                try preserve(root, source: source); try noStaging(root)
                let retry = EagleCompositionStore(applicationSupportDirectory: root)
                require(try same(retry.matches, (0..<3).map(record)), "another instance could not retry migration")
                require(try Data(contentsOf: current(root)) == source, "retry changed original bytes")
            }
        }
        for winner in [try encode([record(8)]), try encode([]), Data("corrupt-winner".utf8)] {
            try scratch { root in
                let source = try seeded(root)
                let injected = MigrationFileManager(); injected.linkMode = .winner(winner)
                let store = EagleCompositionStore(applicationSupportDirectory: root, fileManager: injected)
                require(injected.linkCalls == 1, "conflict fixture did not reach exclusive publication")
                require(try Data(contentsOf: current(root)) == winner, "migration clobbered a competing destination")
                if let decoded = try? PropertyListDecoder().decode([EagleSavedComposition].self, from: winner) {
                    require(try same(store.matches, decoded), "competing valid canonical was not loaded")
                } else { require(store.matches.isEmpty, "corrupt winner revived legacy"); try blocked(store, expected: []) }
                try preserve(root, source: source); try noStaging(root)
            }
        }
        try scratch { root in
            let source = try seeded(root)
            let injected = MigrationFileManager(); injected.linkMode = .corruptStage
            let store = EagleCompositionStore(applicationSupportDirectory: root, fileManager: injected)
            require(injected.linkCalls == 1, "readback fixture did not reach publication")
            require(store.matches.isEmpty, "corrupt published readback fell back to legacy")
            try blocked(store, expected: []); try preserve(root, source: source); try noStaging(root)
            require(try Data(contentsOf: current(root)) == Data("corrupt-staging".utf8), "readback failure deleted/replaced the destination")
        }
        try scratch { root in
            let source = try seeded(root)
            let injected = MigrationFileManager(); injected.deniedAttributePath = current(root).path
            let store = EagleCompositionStore(applicationSupportDirectory: root, fileManager: injected)
            require(store.matches.isEmpty, "canonical metadata denial was treated as absence")
            try blocked(store, expected: []); try preserve(root, source: source)
            require(!fm.fileExists(atPath: current(root).path), "attribute denial created a canonical file")
        }
        try scratch { root in
            let source = try seeded(root)
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            let before = try Data(contentsOf: current(root)); let expected = store.matches
            let directory = current(root).deletingLastPathComponent()
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
            try blocked(store, expected: expected)
            require(try Data(contentsOf: current(root)) == before, "failed atomic save/delete changed prior bytes")
            try preserve(root, source: source)
        }
    }

    static func process(_ stage: String, root: URL) throws {
        require(root.lastPathComponent == "eagle-composition-fixture-process", "refusing a nonfixture process path")
        if stage == "migrate" {
            let source = try seeded(root, unknownFields: true)
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            require(try same(store.matches, (0..<3).map(record)), "process migration changed records")
            require(try Data(contentsOf: current(root)) == source, "process migration changed original bytes")
        } else {
            let original = try Data(contentsOf: legacy(root))
            let store = EagleCompositionStore(applicationSupportDirectory: root)
            if stage == "save" {
                require(try same(store.matches, (0..<3).map(record)), "new process could not reload migrated records")
                try store.save(record(7))
            } else if stage == "clear" {
                require(try same(store.matches, [record(7)] + (0..<3).map(record)), "new process lost later save")
                for item in store.matches { try store.delete(item) }
            } else if stage == "reload-empty" {
                require(try store.matches.isEmpty && decode(current(root)).isEmpty, "new process revived deleted legacy records")
            } else { preconditionFailure("Unknown process stage") }
            try preserve(root, source: original)
        }
        try noStaging(root)
        print("PASS: composition process stage \(stage)")
    }
}

@main enum CompositionMain {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 3 {
            try CompositionChecks.process(CommandLine.arguments[1], root: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        try CompositionChecks.parityCases(); try CompositionChecks.authorityCases(); try CompositionChecks.failureCases()
        print("PASS: \(CompositionChecks.cases) composition scratch cases; frozen behavior, exact migration bytes, canonical authority, corruption, no-clobber conflicts, failure consistency and cleanup")
    }
}
