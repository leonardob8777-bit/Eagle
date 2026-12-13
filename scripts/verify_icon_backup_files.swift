import Foundation

nonisolated struct Layout {
    let root: URL
    let bundleIdentifier = "org.eagle.fixture"
    let version = "2.5β"
    var directory: URL { root.appendingPathComponent("backups", isDirectory: true) }
    var bundleURL: URL { root.appendingPathComponent("bundle", isDirectory: true) }
    func current(_ name: String) -> URL {
        directory.appendingPathComponent(bundleIdentifier + "----" + version + "----" + name)
    }
    func legacy(_ name: String) -> URL {
        directory.appendingPathComponent(bundleIdentifier + "----" + name)
    }
    func source(_ name: String) -> URL { bundleURL.appendingPathComponent(name) }
}

nonisolated struct Write: Equatable {
    let path: String
    let data: Data
}

nonisolated struct Failure: Equatable {
    let domain: String
    let code: Int
    let message: String
}

nonisolated enum Entry: Equatable {
    case directory
    case file(Data)
}

nonisolated struct Outcome: Equatable {
    let beforeLookup: [String]
    let afterLookup: [String]
    let backupPaths: [String]
    let writes: [Write]
    let failure: Failure?
    let tree: [String: Entry]
}

@MainActor enum ReferenceWrites {
    static var handler: ((String, Data) -> (ok: Bool, message: String))?
}

@MainActor final class laramgr {
    static let shared = laramgr()
    func lara_overwritefile(target: String, data: Data) -> (ok: Bool, message: String) {
        guard let handler = ReferenceWrites.handler else { preconditionFailure("Missing scratch writer") }
        return handler(target, data)
    }
}

@MainActor struct ReferenceBackups {
    let originalIconsDir: URL
    let bundleIdentifier: String
    let version: String
    let bundleURL: URL
    let pngIconPaths: [String]
}

@main struct Checks {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let first = "Icon.png"
        let second = "Icône 🦅.png"
        let third = "Third.png"
        let missing = "Missing.png"
        let existing = Data("original backup 秋 🦅".utf8)
        let themed = Data("current themed bytes".utf8)
        let legacy = Data([0, 255, 7, 0, 33])
        let neighbor = Data("unrelated content stays intact".utf8)
        var cases = 0

        func relative(_ path: String, in layout: Layout) -> String {
            precondition(path.hasPrefix(layout.root.path + "/"))
            return String(path.dropFirst(layout.root.path.count))
        }

        func snapshot(_ layout: Layout) throws -> [String: Entry] {
            var result: [String: Entry] = [:]
            let names = fm.enumerator(atPath: layout.root.path)!
            for case let path as String in names {
                let url = layout.root.appendingPathComponent(path)
                var isDirectory = ObjCBool(false)
                precondition(fm.fileExists(atPath: url.path, isDirectory: &isDirectory))
                result["/" + path] = isDirectory.boolValue ? .directory : .file(try Data(contentsOf: url))
            }
            return result
        }

        func expectBytes(_ data: Data, at url: URL) throws {
            let actual = try Data(contentsOf: url)
            precondition(actual == data, url.lastPathComponent)
        }

        func run(
            _ layout: Layout, names: [String], reference: Bool,
            backup: Bool, restore: Bool, failAt: Int?
        ) throws -> Outcome {
            let old = ReferenceBackups(
                originalIconsDir: layout.directory, bundleIdentifier: layout.bundleIdentifier,
                version: layout.version, bundleURL: layout.bundleURL, pngIconPaths: names
            )
            let current = EagleIconBackupFiles(
                directory: layout.directory, bundleIdentifier: layout.bundleIdentifier, version: layout.version
            )
            func lookup(_ name: String) -> String {
                let value = reference ? old.backedUpIconURL(fileName: name) : current.backedUpURL(fileName: name)
                return value.map { relative($0.path, in: layout) } ?? "<missing>"
            }
            var writes: [Write] = []
            let writer: (String, Data) -> (ok: Bool, message: String) = { path, data in
                let url = URL(fileURLWithPath: path)
                precondition(url.deletingLastPathComponent().path == layout.bundleURL.path)
                let index = writes.count
                writes.append(Write(path: relative(path, in: layout), data: data))
                if index == failAt { return (false, "simulated writer failure #\(index)") }
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    preconditionFailure("Scratch writer failed: \(error)")
                }
                return (true, "simulated success")
            }
            ReferenceWrites.handler = writer
            defer { ReferenceWrites.handler = nil }
            let beforeLookup = names.map(lookup)
            let backupPaths = names.map {
                relative((reference ? old.backupIconURL(fileName: $0) : current.backupURL(fileName: $0)).path, in: layout)
            }
            var failure: Failure?
            if backup {
                if reference { old.backUpPNGIcons() }
                else {
                    do { try current.backup(names: names, bundleURL: layout.bundleURL) }
                    catch {
                        let error = error as NSError
                        failure = Failure(
                            domain: error.domain, code: error.code,
                            message: error.localizedDescription.replacingOccurrences(of: layout.root.path, with: "<root>")
                        )
                    }
                }
            }
            let afterLookup = names.map(lookup)
            if restore && failure == nil {
                do {
                    if reference { try old.restorePNGIcons() }
                    else { try current.restore(names: names, bundleURL: layout.bundleURL, write: writer) }
                } catch {
                    let error = error as NSError
                    failure = Failure(
                        domain: error.domain, code: error.code,
                        message: error.localizedDescription.replacingOccurrences(of: layout.root.path, with: "<root>")
                    )
                }
            }
            return Outcome(
                beforeLookup: beforeLookup, afterLookup: afterLookup, backupPaths: backupPaths,
                writes: writes, failure: failure, tree: try snapshot(layout)
            )
        }

        func exercise(
            _ title: String, names: [String], backup: Bool = false, restore: Bool = false,
            failAt: Int? = nil, compareReference: Bool = true,
            configure: (Layout) throws -> Void,
            check: (Layout, Outcome) throws -> Void
        ) throws {
            let base = root.appendingPathComponent(title, isDirectory: true)
            var outcomes: [Outcome] = []
            for reference in [true, false] {
                let layout = Layout(root: base.appendingPathComponent(reference ? "reference" : "current"))
                try fm.createDirectory(at: layout.directory, withIntermediateDirectories: true)
                try fm.createDirectory(at: layout.bundleURL, withIntermediateDirectories: true)
                try neighbor.write(to: layout.root.appendingPathComponent("keep.txt"))
                try neighbor.write(to: layout.bundleURL.appendingPathComponent("foreign.bin"))
                try configure(layout)
                let outcome = try run(
                    layout, names: names, reference: reference, backup: backup, restore: restore,
                    failAt: failAt
                )
                outcomes.append(outcome)
                try expectBytes(neighbor, at: layout.root.appendingPathComponent("keep.txt"))
                try expectBytes(neighbor, at: layout.bundleURL.appendingPathComponent("foreign.bin"))
                if !reference { try check(layout, outcome) }
            }
            if compareReference {
                precondition(outcomes[0] == outcomes[1], "Differential mismatch: " + title)
            }
            cases += 1
        }

        try exercise("fresh-copy", names: [first, second, missing], backup: true, configure: { layout in
            try existing.write(to: layout.source(first))
            try legacy.write(to: layout.source(second))
        }, check: { layout, outcome in
            try expectBytes(existing, at: layout.current(first))
            try expectBytes(legacy, at: layout.current(second))
            precondition(outcome.afterLookup.last == "<missing>" && outcome.writes.isEmpty && outcome.failure == nil)
            precondition(outcome.backupPaths[1] == "/backups/org.eagle.fixture----2.5β----Icône 🦅.png")
        })
        try exercise("current-wins", names: [first], backup: true, restore: true, configure: { layout in
            try existing.write(to: layout.current(first))
            try legacy.write(to: layout.legacy(first))
            try themed.write(to: layout.source(first))
        }, check: { layout, outcome in
            try expectBytes(existing, at: layout.current(first))
            try expectBytes(legacy, at: layout.legacy(first))
            try expectBytes(existing, at: layout.source(first))
            precondition(outcome.beforeLookup == outcome.afterLookup && outcome.writes.map(\.data) == [existing])
        })
        try exercise("legacy-migration", names: [second], backup: true, restore: true, configure: { layout in
            try legacy.write(to: layout.legacy(second))
            try themed.write(to: layout.source(second))
        }, check: { layout, outcome in
            precondition(!fm.fileExists(atPath: layout.legacy(second).path))
            try expectBytes(legacy, at: layout.current(second))
            try expectBytes(legacy, at: layout.source(second))
            precondition(outcome.beforeLookup != outcome.afterLookup && outcome.failure == nil)
        })
        try exercise("missing-source-keeps-legacy", names: [first], backup: true, restore: true, configure: { layout in
            try legacy.write(to: layout.legacy(first))
        }, check: { layout, outcome in
            precondition(!fm.fileExists(atPath: layout.current(first).path))
            try expectBytes(legacy, at: layout.legacy(first))
            try expectBytes(legacy, at: layout.source(first))
            precondition(outcome.beforeLookup == outcome.afterLookup && outcome.writes.count == 1)
        })
        try exercise("restore-order", names: [missing, second, first], restore: true, configure: { layout in
            try legacy.write(to: layout.legacy(second))
            try existing.write(to: layout.current(first))
        }, check: { layout, outcome in
            precondition(outcome.writes == [Write(path: "/bundle/" + second, data: legacy), Write(path: "/bundle/" + first, data: existing)])
            try expectBytes(legacy, at: layout.source(second))
            try expectBytes(existing, at: layout.source(first))
            precondition(outcome.failure == nil)
        })
        try exercise("backup-error-stops-apply", names: [first], backup: true, compareReference: false, configure: { layout in
            try fm.removeItem(at: layout.directory)
            try existing.write(to: layout.source(first))
        }, check: { layout, outcome in
            precondition(!fm.fileExists(atPath: layout.directory.path))
            try expectBytes(existing, at: layout.source(first))
            precondition(outcome.afterLookup == ["<missing>"] &&
                         outcome.failure?.domain == "IconThemer" && outcome.failure?.code == 18 &&
                         outcome.writes.isEmpty)
        })
        try exercise("read-error-before-write", names: [first], restore: true, compareReference: false, configure: { layout in
            try fm.createDirectory(at: layout.current(first), withIntermediateDirectories: false)
            try themed.write(to: layout.source(first))
        }, check: { layout, outcome in
            precondition(outcome.failure != nil && outcome.failure?.domain != "IconThemer" && outcome.writes.isEmpty)
            try expectBytes(themed, at: layout.source(first))
        })
        try exercise("first-write-failure", names: [first, second], restore: true, failAt: 0, configure: { layout in
            for name in [first, second] {
                try existing.write(to: layout.current(name))
                try themed.write(to: layout.source(name))
            }
        }, check: { layout, outcome in
            precondition(outcome.writes.count == 1 && outcome.failure == Failure(
                domain: "IconThemer", code: 2, message: "org.eagle.fixture: simulated writer failure #0"
            ))
            for name in [first, second] { try expectBytes(themed, at: layout.source(name)) }
        })
        try exercise("second-write-stops-rest", names: [first, second, third], restore: true, failAt: 1, configure: { layout in
            for name in [first, second, third] {
                try existing.write(to: layout.current(name))
                try themed.write(to: layout.source(name))
            }
        }, check: { layout, outcome in
            precondition(outcome.writes.map(\.path) == ["/bundle/" + first, "/bundle/" + second])
            precondition(outcome.failure == Failure(domain: "IconThemer", code: 2, message: "org.eagle.fixture: simulated writer failure #1"))
            try expectBytes(existing, at: layout.source(first))
            for name in [second, third] { try expectBytes(themed, at: layout.source(name)) }
        })
        try exercise("duplicate", names: [first, first], restore: true, configure: { layout in
            try existing.write(to: layout.current(first))
        }, check: { layout, outcome in
            precondition(outcome.writes.map(\.data) == [existing, existing] && outcome.failure == nil)
            try expectBytes(existing, at: layout.source(first))
        })
        try exercise("missing-backups", names: [missing], backup: true, restore: true, configure: { _ in }, check: { _, outcome in
            precondition(outcome.beforeLookup == ["<missing>"] && outcome.afterLookup == ["<missing>"])
            precondition(outcome.writes.isEmpty && outcome.failure == nil)
        })

        // A late failure while preparing one app must stop its entire theme
        // write, even though earlier originals have already been saved.
        let late = Layout(root: root.appendingPathComponent("late-backup-failure"))
        try fm.createDirectory(at: late.directory, withIntermediateDirectories: true)
        try fm.createDirectory(at: late.bundleURL, withIntermediateDirectories: true)
        try existing.write(to: late.source(first))
        let unrelatedLate = late.root.appendingPathComponent("unrelated")
        try legacy.write(to: unrelatedLate)
        try fm.createSymbolicLink(at: late.source(second), withDestinationURL: unrelatedLate)
        let lateStore = EagleIconBackupFiles(
            directory: late.directory, bundleIdentifier: late.bundleIdentifier, version: late.version
        )
        var themeWrites = 0
        var lateFailure: NSError?
        do {
            try lateStore.backup(names: [first, second], bundleURL: late.bundleURL)
            themeWrites += 1 // The caller's setPNGIcons must only run after full preflight.
        } catch {
            lateFailure = error as NSError
        }
        precondition(lateFailure?.domain == "IconThemer" && lateFailure?.code == 18 && themeWrites == 0)
        try expectBytes(existing, at: late.current(first))
        try expectBytes(existing, at: late.source(first))
        try expectBytes(legacy, at: unrelatedLate)
        cases += 1

        // These cases deliberately differ from the inherited implementation:
        // a reported writer success is insufficient without exact readback.
        for mode in ["no-op", "partial-recovered", "partial-unrecovered"] {
            let layout = Layout(root: root.appendingPathComponent("verified-" + mode))
            try fm.createDirectory(at: layout.directory, withIntermediateDirectories: true)
            try fm.createDirectory(at: layout.bundleURL, withIntermediateDirectories: true)
            try existing.write(to: layout.current(first))
            try themed.write(to: layout.source(first))
            let current = EagleIconBackupFiles(
                directory: layout.directory, bundleIdentifier: layout.bundleIdentifier, version: layout.version
            )
            var writes = 0
            var failure: NSError?
            do {
                try current.restore(names: [first], bundleURL: layout.bundleURL) { path, data in
                    precondition(path == layout.source(first).path)
                    writes += 1
                    if mode == "no-op" { return (true, "simulated no-op") }
                    if writes == 1 {
                        try! Data("partial".utf8).write(to: layout.source(first))
                        return (true, "simulated short write")
                    }
                    if mode == "partial-unrecovered" { return (false, "rollback failed") }
                    try! data.write(to: layout.source(first))
                    return (true, "rollback completed")
                }
            } catch {
                failure = error as NSError
            }
            precondition(failure?.domain == "IconThemer" && failure?.code == 2)
            precondition(writes == (mode == "no-op" ? 1 : 2))
            precondition(failure!.localizedDescription.contains(
                mode == "partial-unrecovered" ? "recovery could not be verified" : "previous image is preserved"
            ))
            try expectBytes(mode == "partial-unrecovered" ? Data("partial".utf8) : themed,
                            at: layout.source(first))
            try expectBytes(existing, at: layout.current(first))
            cases += 1
        }

        // Invalid copies must fail before calling the native writer. A
        // symlink cannot substitute external data for an original backup.
        for kind in ["empty", "oversized", "symlink"] {
            let layout = Layout(root: root.appendingPathComponent("invalid-" + kind))
            try fm.createDirectory(at: layout.directory, withIntermediateDirectories: true)
            try fm.createDirectory(at: layout.bundleURL, withIntermediateDirectories: true)
            try themed.write(to: layout.source(first))
            let unrelated = layout.root.appendingPathComponent("unrelated")
            try existing.write(to: unrelated)
            switch kind {
            case "empty": try Data().write(to: layout.current(first))
            case "oversized": try Data(repeating: 1, count: 16 * 1024 * 1024 + 1).write(to: layout.current(first))
            default: try fm.createSymbolicLink(at: layout.current(first), withDestinationURL: unrelated)
            }
            let current = EagleIconBackupFiles(
                directory: layout.directory, bundleIdentifier: layout.bundleIdentifier, version: layout.version
            )
            var writes = 0
            var failure: Error?
            do {
                try current.restore(names: [first], bundleURL: layout.bundleURL) { _, _ in
                    writes += 1
                    return (true, "unexpected write")
                }
            } catch {
                failure = error
            }
            precondition(failure != nil && writes == 0)
            try expectBytes(themed, at: layout.source(first))
            try expectBytes(existing, at: unrelated)
            cases += 1
        }
        print("PASS: \(cases) PNG backup/restore cases; complete backup preflight, legacy route, exact readback and rollback")
    }
}
