import Foundation

@MainActor enum CompleteStyleEngineError: Error { case passcodeOriginalBackupFailed }
nonisolated enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
@MainActor final class EagleGuardianStore {
    static let shared = EagleGuardianStore()
    var lastArchiveIssue: String?
    func archive(_ snapshot: CompleteStyleUndoSnapshot) async throws { RecoveryStorageFixture.archived += 1 }
    func reportArchiveIssue(_ error: Error) { lastArchiveIssue = error.localizedDescription }
    func clearArchiveIssue() { lastArchiveIssue = nil }
}
@MainActor final class EagleAccessManager {
    static let shared = EagleAccessManager()
    func logmsg(_ message: String) {}
}

nonisolated final class RecoveryFaultFileManager: FileManager, @unchecked Sendable {
    var deniedPath: String?
    var failStagingCreation = false
    var denyStagedRecord: String?
    var mutateLegacyAtStagedMarker: URL?
    var mutationBytes: Data?
    var didMutate = false

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path == deniedPath { throw CocoaError(.fileReadNoPermission) }
        if path.contains("/.EagleCompleteStyles-import-") {
            if URL(fileURLWithPath: path).lastPathComponent == denyStagedRecord {
                throw CocoaError(.fileReadNoPermission)
            }
            if path.hasSuffix("/StorageVersion"), !didMutate,
               let target = mutateLegacyAtStagedMarker, let mutationBytes {
                didMutate = true
                try mutationBytes.write(to: target, options: .atomic)
            }
        }
        return try super.attributesOfItem(atPath: path)
    }

    override func createDirectory(
        at url: URL, withIntermediateDirectories: Bool, attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        if failStagingCreation && url.lastPathComponent.hasPrefix(".EagleCompleteStyles-import-") {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: attributes)
    }
}

nonisolated final class RecoveryBackgroundFileManager: FileManager, @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var didBlock = false
    private var workerReads = 0

    var observedWorkerReads: Int {
        lock.lock(); defer { lock.unlock() }
        return workerReads
    }

    func waitUntilEntered() { entered.wait() }

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path.contains("/LaraCompleteStyles/") && !Thread.isMainThread {
            lock.lock()
            workerReads += 1
            let shouldBlock = path.hasSuffix("/LastChange.plist") && !didBlock
            if shouldBlock { didBlock = true }
            lock.unlock()
            if shouldBlock {
                entered.signal()
                proceed.wait()
            }
        }
        return try super.attributesOfItem(atPath: path)
    }
}

nonisolated final class RecoveryCountingFileManager: FileManager, @unchecked Sendable {
    private let lock = NSLock()
    private var legacyAttributeReads = 0

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return legacyAttributeReads
    }

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path.contains("/LaraCompleteStyles/") {
            lock.lock()
            legacyAttributeReads += 1
            lock.unlock()
        }
        return try super.attributesOfItem(atPath: path)
    }
}

nonisolated final class RecoveryPublicationCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    func increment() { lock.lock(); value += 1; lock.unlock() }
}

nonisolated enum RecoveryAsyncFixture {
    static let manager = RecoveryBackgroundFileManager()
}

@MainActor enum RecoveryStorageFixture {
    typealias Record = EagleStyleRecoveryStorage.Record
    static let fm = FileManager.default
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static var count = 0
    static var archived = 0
    static var storeAdapter = EagleStyleRecoveryStorage(applicationSupportDirectory: root)
    static var legacy: URL { root.appendingPathComponent("LaraCompleteStyles", isDirectory: true) }
    static var current: URL { root.appendingPathComponent("EagleCompleteStyles", isDirectory: true) }
    static let marker = Data("EagleStyleRecoveryStorage/1\n".utf8)
    static let original = [CompleteStyleFileSnapshot(path: "/cache/東京/0.png", data: Data([0, 1, 255]))]
    static var snapshot: CompleteStyleUndoSnapshot {
        var value = CompleteStyleUndoSnapshot(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000), previousActiveName: "Anterior 🦅",
            previousActivePackID: "old", previousVisualPackID: "old", passcodeFiles: original,
            cardFile: nil, installedWallpaperPaths: ["/poster/A"], changedComponents: ["passcode"]
        )
        value.transactionID = UUID(uuidString: "12345678-1234-5678-ABCD-123456789012")
        value.previousDockCapacity = 5
        value.wallpaperDirectoriesToRestore = []
        return value
    }
    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) {
        do { let result = try value(); precondition(result, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }
    static func tagged(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("FAIL: expected recovery read error") }
        catch is EagleStyleRecoveryReadError {}
        catch { preconditionFailure("FAIL: untagged error \(error)") }
    }
    static func taggedAsync(_ action: () async throws -> Void) async {
        do { try await action(); preconditionFailure("FAIL: expected recovery read error") }
        catch is EagleStyleRecoveryReadError {}
        catch { preconditionFailure("FAIL: untagged error \(error)") }
    }
    static func clean() throws {
        for path in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            try fm.removeItem(at: path)
        }
    }
    static func run(_ name: String, _ action: () throws -> Void) throws {
        try clean()
        do { try action(); count += 1 }
        catch { preconditionFailure("FAIL: \(name): \(error)") }
    }
    static func store(fileManager: FileManager = .default) -> EagleStyleRecoveryStorage {
        EagleStyleRecoveryStorage(applicationSupportDirectory: root, fileManager: fileManager)
    }
    static func path(_ record: Record, in directory: URL) -> URL {
        directory.appendingPathComponent(record.rawValue)
    }
    static func encode<Value: Encodable>(
        _ value: Value, format: PropertyListSerialization.PropertyListFormat = .binary
    ) throws -> Data {
        let encoder = PropertyListEncoder(); encoder.outputFormat = format
        return try encoder.encode(value)
    }
    static func recordBytes(format: PropertyListSerialization.PropertyListFormat = .binary) throws -> [Record: Data] {
        let snapshotData = try encode(snapshot, format: format)
        var object = try PropertyListSerialization.propertyList(from: snapshotData, format: nil) as! [String: Any]
        object["futureUnknownField"] = ["retain": "raw bytes"]
        let raw = try PropertyListSerialization.data(fromPropertyList: object, format: format, options: 0)
        return [.lastChange: raw, .pendingChange: snapshotData, .originalPasscode: try encode(original, format: format)]
    }
    static func seed(_ bytes: [Record: Data], in directory: URL) throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for (record, data) in bytes { try data.write(to: path(record, in: directory)) }
    }
    static func authorize(_ bytes: [Record: Data] = [:]) throws {
        try seed(bytes, in: current)
        try marker.write(to: current.appendingPathComponent("StorageVersion"))
    }
    static func signature(_ directory: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        func visit(_ url: URL, relative: String) throws {
            let attrs = try fm.attributesOfItem(atPath: url.path)
            switch attrs[.type] as? FileAttributeType {
            case .typeDirectory:
                result[relative] = "directory"
                for child in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                    try visit(child, relative: relative + "/" + child.lastPathComponent)
                }
            case .typeSymbolicLink:
                result[relative] = "link:" + (try fm.destinationOfSymbolicLink(atPath: url.path))
            default:
                result[relative] = try Data(contentsOf: url).base64EncodedString()
            }
        }
        try visit(directory, relative: ".")
        return result
    }
    static func noOwnedStages(except allowed: String? = nil) throws {
        let leftovers = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(".EagleCompleteStyles-import-") && $0.lastPathComponent != allowed }
        require(leftovers.isEmpty, "migration left its staging directory")
    }
    static func readSnapshot(_ record: Record, from storage: EagleStyleRecoveryStorage) throws -> CompleteStyleUndoSnapshot? {
        try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: storage.url(for: record))
    }
    static func suite() throws {
        try run("fresh absence and lazy metadata") {
            let storage = store()
            require(try !storage.hasLastChange(), "fresh storage invented an Undo")
            storage.prewarmLegacyImportIfPresent()
            require(try fm.contentsOfDirectory(atPath: root.path).isEmpty, "availability initialized storage")
            let target = try storage.url(for: .lastChange)
            require(target == path(.lastChange, in: current), "wrong current URL")
            require(try Data(contentsOf: current.appendingPathComponent("StorageVersion")) == marker, "missing authority marker")
            require(try readSnapshot(.lastChange, from: storage) == nil, "absence became a record")
        }
        try run("genuinely missing support directories") {
            let support = root.appendingPathComponent("missing/support", isDirectory: true)
            let storage = EagleStyleRecoveryStorage(applicationSupportDirectory: support)
            require(try !storage.hasLastChange(), "missing support became an Undo")
            require(!fm.fileExists(atPath: support.path), "metadata created support directories")
            let target = try storage.url(for: .lastChange)
            require(target.deletingLastPathComponent().deletingLastPathComponent() == support, "missing support resolved outside its root")
            require(try EagleStyleRecoveryFileReader.readDataIfPresent(at: target) == nil, "missing support invented data")
        }
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            try run("exact full import \(format)") {
                let bytes = try recordBytes(format: format); try seed(bytes, in: legacy)
                let unknown = legacy.appendingPathComponent("unrelated/note")
                try fm.createDirectory(at: unknown.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("keep".utf8).write(to: unknown)
                let before = try signature(legacy)
                let storage = store()
                require(try storage.hasLastChange(), "legacy Undo missing")
                require(!fm.fileExists(atPath: current.path), "metadata migrated eagerly")
                for record in Record.allCases {
                    require(try Data(contentsOf: storage.url(for: record)) == bytes[record], "import changed raw bytes")
                }
                require(try signature(legacy) == before, "legacy source changed")
                require(!fm.fileExists(atPath: current.appendingPathComponent("unrelated").path), "unknown legacy data was imported")
                try noOwnedStages()
            }
        }
        for only in Record.allCases {
            try run("single legacy record \(only.rawValue)") {
                let bytes = try recordBytes(); try seed([only: bytes[only]!], in: legacy)
                let storage = store()
                _ = try storage.url(for: .pendingChange)
                for record in Record.allCases {
                    let data = try EagleStyleRecoveryFileReader.readDataIfPresent(at: storage.url(for: record))
                    require(data == (record == only ? bytes[only] : nil), "partial import invented or dropped a record")
                }
            }
        }
        try run("empty originals retain fallback semantics") {
            let data = try encode([CompleteStyleFileSnapshot]())
            try seed([.originalPasscode: data], in: legacy)
            require(try Data(contentsOf: store().url(for: .originalPasscode)) == data, "empty originals were rejected or rewritten")
        }
        for record in Record.allCases {
            for mode in ["corrupt", "empty", "directory", "symlink", "dangling"] {
                try run("invalid legacy \(record.rawValue) \(mode)") {
                    try seed(try recordBytes(), in: legacy)
                    let target = path(record, in: legacy); try fm.removeItem(at: target)
                    switch mode {
                    case "corrupt": try Data("broken".utf8).write(to: target)
                    case "empty": try Data().write(to: target)
                    case "directory": try fm.createDirectory(at: target, withIntermediateDirectories: false)
                    default:
                        let backing = legacy.appendingPathComponent("backing")
                        if mode == "symlink" { try encode(snapshot).write(to: backing) }
                        try fm.createSymbolicLink(at: target, withDestinationURL: backing)
                    }
                    let before = try signature(legacy)
                    if record == .lastChange {
                        require(try store().hasLastChange(), "metadata hid an existing invalid Undo")
                        require(!fm.fileExists(atPath: current.path), "metadata decoded/migrated an invalid record")
                    }
                    tagged { _ = try store().url(for: .lastChange) }
                    require(!fm.fileExists(atPath: current.path), "invalid source published a destination")
                    require(try signature(legacy) == before, "invalid source was modified")
                    try noOwnedStages()
                }
            }
        }
        for mode in ["file", "symlink", "dangling"] {
            try run("invalid legacy directory \(mode)") {
                if mode == "file" { try Data("keep".utf8).write(to: legacy) }
                else {
                    let backing = root.appendingPathComponent("legacy-backing")
                    if mode == "symlink" { try seed(try recordBytes(), in: backing) }
                    try fm.createSymbolicLink(at: legacy, withDestinationURL: backing)
                }
                tagged { _ = try store().url(for: .lastChange) }
                require(!fm.fileExists(atPath: current.path), "invalid legacy directory migrated")
            }
        }
        for mode in ["file", "symlink", "dangling"] {
            try run("invalid current directory \(mode)") {
                try seed(try recordBytes(), in: legacy)
                if mode == "file" { try Data("keep current".utf8).write(to: current) }
                else {
                    let backing = root.appendingPathComponent("current-backing", isDirectory: true)
                    if mode == "symlink" {
                        try seed(try recordBytes(), in: backing)
                        try marker.write(to: backing.appendingPathComponent("StorageVersion"))
                    }
                    try fm.createSymbolicLink(at: current, withDestinationURL: backing)
                }
                let before = try signature(current)
                tagged { _ = try store().hasLastChange() }
                tagged { _ = try store().url(for: .lastChange) }
                require(try signature(current) == before, "invalid current was replaced")
            }
        }
        for mode in ["missing", "empty", "corrupt", "oversize", "directory", "symlink"] {
            try run("invalid authority marker \(mode)") {
                try seed(try recordBytes(), in: legacy)
                try fm.createDirectory(at: current, withIntermediateDirectories: false)
                let target = current.appendingPathComponent("StorageVersion")
                switch mode {
                case "empty": try Data().write(to: target)
                case "corrupt": try Data("other version".utf8).write(to: target)
                case "oversize": try Data(repeating: 65, count: 1024 * 1024).write(to: target)
                case "directory": try fm.createDirectory(at: target, withIntermediateDirectories: false)
                case "symlink":
                    let backing = root.appendingPathComponent("marker-backing")
                    try marker.write(to: backing); try fm.createSymbolicLink(at: target, withDestinationURL: backing)
                default: break
                }
                let before = try signature(current)
                tagged { _ = try store().url(for: .lastChange) }
                tagged { _ = try store().hasLastChange() }
                require(try signature(current) == before, "invalid current directory was replaced or mixed")
            }
        }
        try run("current empty authority and corrupt record never fall back") {
            try seed(try recordBytes(), in: legacy); try authorize()
            require(try !store().hasLastChange(), "current authority resurrected legacy Undo")
            require(try readSnapshot(.lastChange, from: store()) == nil, "current absence fell back")
            let bad = Data("broken current".utf8); try bad.write(to: path(.lastChange, in: current))
            require(try store().hasLastChange(), "current corrupt entry hidden")
            tagged { _ = try readSnapshot(.lastChange, from: store()) }
            require(try Data(contentsOf: path(.lastChange, in: current)) == bad, "current corruption replaced from legacy")
        }
        try run("metadata denial does not become absence") {
            try seed(try recordBytes(), in: legacy)
            let manager = RecoveryFaultFileManager(); manager.deniedPath = path(.pendingChange, in: legacy).path
            tagged { _ = try store(fileManager: manager).url(for: .lastChange) }
            require(!fm.fileExists(atPath: current.path), "metadata denial published a partial set")
            manager.deniedPath = current.path
            tagged { _ = try store(fileManager: manager).url(for: .lastChange) }
        }
        try run("staging creation failure preserves source") {
            try seed(try recordBytes(), in: legacy); let before = try signature(legacy)
            let manager = RecoveryFaultFileManager(); manager.failStagingCreation = true
            tagged { _ = try store(fileManager: manager).url(for: .lastChange) }
            require(try signature(legacy) == before, "staging failure changed originals")
            require(!fm.fileExists(atPath: current.path), "staging failure left authority")
            try noOwnedStages()
        }
        try run("staged readback failure preserves source") {
            try seed(try recordBytes(), in: legacy); let before = try signature(legacy)
            let manager = RecoveryFaultFileManager(); manager.denyStagedRecord = Record.pendingChange.rawValue
            tagged { _ = try store(fileManager: manager).url(for: .lastChange) }
            require(try signature(legacy) == before, "readback failure changed originals")
            require(!fm.fileExists(atPath: current.path), "failed readback published current")
            try noOwnedStages()
        }
        try run("legacy changes while staging prevent publication") {
            try seed(try recordBytes(), in: legacy)
            var changed = snapshot; changed.previousDockCapacity = 4
            let bytes = try encode(changed)
            let manager = RecoveryFaultFileManager()
            manager.mutateLegacyAtStagedMarker = path(.pendingChange, in: legacy)
            manager.mutationBytes = bytes
            tagged { _ = try store(fileManager: manager).url(for: .lastChange) }
            require(manager.didMutate, "source-change fixture did not run")
            require(try Data(contentsOf: path(.pendingChange, in: legacy)) == bytes, "migration overwrote concurrent source update")
            require(!fm.fileExists(atPath: current.path), "a changed legacy set was published")
            try noOwnedStages()
        }
        try run("publication failure and safe retry") {
            try seed(try recordBytes(), in: legacy); let before = try signature(legacy)
            let failing = EagleStyleRecoveryStorage(applicationSupportDirectory: root, publication: { _, _ in
                throw CocoaError(.fileWriteUnknown)
            })
            tagged { _ = try failing.url(for: .lastChange) }
            require(try signature(legacy) == before, "publication failure changed originals")
            require(!fm.fileExists(atPath: current.path), "publication failure left current authority")
            try noOwnedStages()
            require(try readSnapshot(.lastChange, from: store())?.previousActiveName == snapshot.previousActiveName, "retry failed")
        }
        try run("failure after publication preserves current authority") {
            let bytes = try recordBytes(); try seed(bytes, in: legacy)
            let manager = RecoveryFaultFileManager()
            let storage = EagleStyleRecoveryStorage(applicationSupportDirectory: root, fileManager: manager, publication: { staged, destination in
                try EagleStyleRecoveryStorage.publishExclusively(staged, to: destination)
                manager.deniedPath = destination.appendingPathComponent("StorageVersion").path
            })
            tagged { _ = try storage.url(for: .lastChange) }
            require(try Data(contentsOf: current.appendingPathComponent("StorageVersion")) == marker, "post-publication failure removed authority")
            for record in Record.allCases {
                require(try Data(contentsOf: store().url(for: record)) == bytes[record], "post-publication failure removed published payload")
                require(try Data(contentsOf: path(record, in: legacy)) == bytes[record], "post-publication failure changed legacy")
            }
            try noOwnedStages()
        }
        for validCompetitor in [false, true] {
            try run("exclusive publication competing directory \(validCompetitor)") {
                try seed(try recordBytes(), in: legacy); let before = try signature(legacy)
                let other = Data("competing data".utf8)
                let racing = EagleStyleRecoveryStorage(applicationSupportDirectory: root, publication: { staged, destination in
                    try fm.createDirectory(at: destination, withIntermediateDirectories: false)
                    if validCompetitor {
                        try marker.write(to: destination.appendingPathComponent("StorageVersion"))
                        try other.write(to: destination.appendingPathComponent("LastChange.plist"))
                    }
                    try EagleStyleRecoveryStorage.publishExclusively(staged, to: destination)
                })
                tagged { _ = try racing.url(for: .lastChange) }
                if validCompetitor {
                    require(try Data(contentsOf: path(.lastChange, in: current)) == other, "exclusive rename replaced competitor")
                    tagged { _ = try readSnapshot(.lastChange, from: store()) }
                } else {
                    require(try fm.contentsOfDirectory(atPath: current.path).isEmpty, "empty competitor was replaced")
                    tagged { _ = try store().url(for: .lastChange) }
                }
                require(try signature(legacy) == before, "race changed legacy source")
                try noOwnedStages()
            }
        }
        try run("private staging complete before publication; leftovers untouched") {
            let bytes = try recordBytes(); try seed(bytes, in: legacy)
            let leftover = root.appendingPathComponent(".EagleCompleteStyles-import-interrupted", isDirectory: true)
            try fm.createDirectory(at: leftover, withIntermediateDirectories: false)
            try Data("foreign evidence".utf8).write(to: leftover.appendingPathComponent("evidence"))
            let before = try signature(leftover)
            var publications = 0
            let storage = EagleStyleRecoveryStorage(applicationSupportDirectory: root, publication: { staged, destination in
                publications += 1
                require(staged.deletingLastPathComponent() == root, "staging is not a sibling")
                let attrs = try fm.attributesOfItem(atPath: staged.path)
                require((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700, "staging is not private")
                require(try Data(contentsOf: staged.appendingPathComponent("StorageVersion")) == marker, "marker not staged")
                for record in Record.allCases {
                    require(try Data(contentsOf: path(record, in: staged)) == bytes[record], "incomplete staging published")
                }
                try EagleStyleRecoveryStorage.publishExclusively(staged, to: destination)
            })
            _ = try storage.url(for: .lastChange); _ = try storage.url(for: .pendingChange)
            require(publications == 1, "existing current was republished")
            require(try signature(leftover) == before, "interrupted stage was removed or imported")
            try noOwnedStages(except: leftover.lastPathComponent)
        }
        try run("current mutation stays authoritative") {
            try seed(try recordBytes(), in: legacy)
            let storage = store(); let target = try storage.url(for: .lastChange)
            var changed = snapshot; changed.previousDockCapacity = 4
            let bytes = try encode(changed); try bytes.write(to: target, options: .atomic)
            require(try Data(contentsOf: store().url(for: .lastChange)) == bytes, "reopen overwrote newer current data")
        }
        for mode in ["file", "symlink"] {
            try run("invalid Application Support \(mode)") {
                let support = root.appendingPathComponent("invalid-support")
                if mode == "file" { try Data("keep".utf8).write(to: support) }
                else { try fm.createSymbolicLink(at: support, withDestinationURL: root) }
                tagged { _ = try EagleStyleRecoveryStorage(applicationSupportDirectory: support).url(for: .lastChange) }
                require(!fm.fileExists(atPath: current.path), "invalid support path was followed")
            }
        }
        print("PASS: \(count) recovery storage cases; exact import, authority, fail-closed errors, exclusive publication and preservation")
    }
    static func phase(_ phase: String) throws {
        if phase == "stale-seed" || phase == "same-seed" {
            try clean()
            var final = snapshot
            final.transactionID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
            var pending = final
            if phase == "stale-seed" {
                pending.transactionID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
            }
            try authorize([
                .lastChange: encode(final),
                .pendingChange: encode(pending),
                .originalPasscode: encode(original)
            ])
            print("PASS: seeded distinct recovery transactions")
        } else if phase == "stale-reopen" || phase == "same-reopen" {
            let finalURL = path(.lastChange, in: current)
            let pendingURL = path(.pendingChange, in: current)
            let finalBytes = try Data(contentsOf: finalURL)
            let pendingBytes = try Data(contentsOf: pendingURL)
            if phase == "stale-reopen" {
                tagged { _ = try CompleteStyleRecoveryReads.validateLatestUndo() }
            } else {
                require(try CompleteStyleRecoveryReads.validateLatestUndo()?.transactionID == snapshotWithAID(),
                        "same-transaction pending record blocked Undo after restart")
            }
            require(try Data(contentsOf: finalURL) == finalBytes &&
                    Data(contentsOf: pendingURL) == pendingBytes,
                    "Undo preflight altered recovery files after restart")
            require(archived == 0, "Undo preflight started an effect after restart")
            print("PASS: fresh-process Undo preflight preserved both recovery files")
        } else if phase == "seed" {
            try clean(); try seed(try recordBytes(), in: legacy)
            _ = try store().url(for: .lastChange)
            print("PASS: fresh-process seed published all three records")
        } else if phase == "clear" {
            for record in Record.allCases { try fm.removeItem(at: store().url(for: record)) }
            require(try Data(contentsOf: current.appendingPathComponent("StorageVersion")) == marker, "clear lost authority marker")
            print("PASS: fresh-process clear retained authority")
        } else {
            let storage = store()
            require(try !storage.hasLastChange(), "restart resurrected cleared Undo")
            for record in Record.allCases {
                require(try EagleStyleRecoveryFileReader.readDataIfPresent(at: storage.url(for: record)) == nil, "restart reimported a cleared legacy record")
                require(fm.fileExists(atPath: path(record, in: legacy).path), "clear removed original legacy record")
            }
            print("PASS: fresh-process reopen did not resurrect legacy records")
        }
    }
    static func snapshotWithAID() -> UUID? {
        UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
    }
    static func bounds() async throws {
        try clean()
        let reducedLimit = 1_024 * 1_024 + 16_384
        var old = snapshot
        old.transactionID = snapshotWithAID()
        let oldBytes = try encode(old)
        let originalBytes = try encode(original)
        try authorize([.lastChange: oldBytes, .originalPasscode: originalBytes])
        let finalURL = path(.lastChange, in: current)
        let pendingURL = path(.pendingChange, in: current)

        var next = snapshot
        next.transactionID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
        next.changedComponents = []
        var preflightTooLarge = next
        preflightTooLarge.displayName = String(repeating: "x", count: 16_384)
        do {
            try CompleteStyleUndoStore.shared.begin(preflightTooLarge)
            preconditionFailure("FAIL: begin exhausted its 1 MiB progress reserve")
        } catch let error as URLError {
            require(error.code == .dataLengthExceedsMaximum, "begin overflow reported the wrong error")
        }
        require(try !fm.fileExists(atPath: pendingURL.path) && Data(contentsOf: finalURL) == oldBytes,
                "failed begin altered durable recovery records")

        try CompleteStyleUndoStore.shared.begin(next)
        let pendingBytes = try Data(contentsOf: pendingURL)

        var tooLarge = next
        tooLarge.installedWallpaperPaths = [String(repeating: "p", count: reducedLimit + 1)]
        do {
            try await CompleteStyleUndoStore.shared.commit(tooLarge)
            preconditionFailure("FAIL: oversized post-begin commit was published")
        } catch let error as URLError {
            require(error.code == .dataLengthExceedsMaximum, "post-begin overflow reported the wrong error")
        }
        require(try Data(contentsOf: pendingURL) == pendingBytes && Data(contentsOf: finalURL) == oldBytes,
                "failed post-begin commit altered Pending or previous LastChange")
        tagged { _ = try CompleteStyleRecoveryReads.validateLatestUndo() }
        require(archived == 0, "failed post-begin commit archived an effect")

        var third = next
        third.transactionID = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")
        tagged { try CompleteStyleUndoStore.shared.begin(third) }
        await taggedAsync { try await CompleteStyleUndoStore.shared.commit(third) }
        CompleteStyleUndoStore.shared.discardPending(ownedBy: third.transactionID)
        tagged { try CompleteStyleUndoStore.shared.clear() }
        tagged { try CompletePasscodeOriginalStore.shared.clear() }
        tagged { try CompletePasscodeOriginalStore.shared.saveIfNeeded([
            .init(path: "/cache/new.png", data: Data([7]))
        ]) }
        require(try Data(contentsOf: pendingURL) == pendingBytes && Data(contentsOf: finalURL) == oldBytes,
                "rejected transaction C or cleanup altered transaction B or previous LastChange")
        require(try Data(contentsOf: path(.originalPasscode, in: current)) == originalBytes,
                "rejected transaction C altered first originals")

        var committed = next
        committed.changedComponents = ["passcode"]
        try await CompleteStyleUndoStore.shared.commit(committed)
        require(!fm.fileExists(atPath: pendingURL.path), "valid commit retained Pending")
        require(try CompleteStyleRecoveryReads.validateLatestUndo()?.transactionID == committed.transactionID,
                "valid commit lost its Undo")
        let committedBytes = try Data(contentsOf: finalURL)
        await taggedAsync { try await CompleteStyleUndoStore.shared.commit(old) }
        await taggedAsync { try await CompleteStyleUndoStore.shared.commit(third) }
        require(try Data(contentsOf: finalURL) == committedBytes && !fm.fileExists(atPath: pendingURL.path),
                "late A or C commit replaced B after its Pending was removed")
        try await CompleteStyleUndoStore.shared.commit(committed)
        require(try Data(contentsOf: finalURL) == committedBytes,
                "same-transaction progress retry changed committed bytes")

        let originalURL = path(.originalPasscode, in: current)
        let savedOriginalBytes = try Data(contentsOf: originalURL)
        let rawOverLimit = CompleteStyleFileSnapshot(
            path: "/cache/new.png", data: Data(repeating: 1, count: reducedLimit + 1)
        )
        do {
            try CompletePasscodeOriginalStore.shared.saveIfNeeded([rawOverLimit])
            preconditionFailure("FAIL: oversized raw original was encoded/published")
        } catch CompleteStyleEngineError.passcodeOriginalBackupFailed {}
        require(try Data(contentsOf: originalURL) == savedOriginalBytes,
                "raw original overflow altered existing first originals")

        let encodedOverLimit = CompleteStyleFileSnapshot(
            path: "/cache/" + String(repeating: "x", count: 2_048),
            data: Data(repeating: 2, count: reducedLimit - 300)
        )
        do {
            try CompletePasscodeOriginalStore.shared.saveIfNeeded([encodedOverLimit])
            preconditionFailure("FAIL: oversized encoded original was published")
        } catch CompleteStyleEngineError.passcodeOriginalBackupFailed {}
        require(try Data(contentsOf: originalURL) == savedOriginalBytes,
                "encoded original overflow altered existing first originals")
        print("PASS: reduced-cap begin/commit/original writer gates preserve prior bytes and valid recovery")
    }
    static func storesPhase(_ phase: String) async throws {
        try clean(); try seed(try recordBytes(), in: legacy)
        let before = try signature(legacy)
        if phase == "stores-failure" {
            storeAdapter = EagleStyleRecoveryStorage(applicationSupportDirectory: root, publication: { _, _ in
                throw CocoaError(.fileWriteUnknown)
            })
            require(CompleteStyleUndoStore.shared.hasSnapshot, "migration failure hid legacy Undo availability")
            tagged { _ = try CompleteStyleUndoStore.shared.load() }
            tagged { _ = try CompleteStyleUndoStore.shared.loadPending() }
            tagged { _ = try CompletePasscodeOriginalStore.shared.load() }
            tagged { try CompleteStyleUndoStore.shared.begin(snapshot) }
            await taggedAsync { try await CompleteStyleUndoStore.shared.commit(snapshot) }
            tagged { try CompletePasscodeOriginalStore.shared.saveIfNeeded(original) }
            tagged { try CompleteStyleUndoStore.shared.clear() }
            CompleteStyleUndoStore.shared.discardPending()
            tagged { try CompletePasscodeOriginalStore.shared.clear() }
            require(!fm.fileExists(atPath: current.path), "failed real store operation published current authority")
            require(archived == 0, "failed commit archived a transaction")
            require(try signature(legacy) == before, "failed real store operation changed legacy data")
            try noOwnedStages()
            print("PASS: actual stores propagate tagged migration errors and preserve all records during failed cleanup")
            return
        }

        require(CompleteStyleUndoStore.shared.hasSnapshot, "actual Undo store lost legacy availability")
        require(!fm.fileExists(atPath: current.path), "actual availability eagerly migrated")
        require(try CompleteStyleUndoStore.shared.loadPending()?.previousActiveName == snapshot.previousActiveName,
                "actual pending load did not migrate through the shared adapter")
        var changed = snapshot; changed.displayName = "New transaction"
        try CompleteStyleUndoStore.shared.begin(changed)
        require(try CompleteStyleUndoStore.shared.loadPending()?.displayName == changed.displayName, "actual begin failed")
        let variant = CompleteStyleFileSnapshot(path: "/cache/東京/0@3x.png", data: Data([3, 4, 5]))
        let themed = CompleteStyleFileSnapshot(path: original[0].path, data: Data([9, 9, 9]))
        try CompletePasscodeOriginalStore.shared.saveIfNeeded([themed, variant])
        let saved = try CompletePasscodeOriginalStore.shared.load() ?? []
        require(saved.count == 2 && saved.first(where: { $0.path == original[0].path })?.data == original[0].data,
                "actual original save replaced the first original")
        require(saved.first(where: { $0.path == variant.path })?.data == variant.data, "actual original save lost a new variant")
        try await CompleteStyleUndoStore.shared.commit(changed)
        require(archived == 1, "actual commit did not archive exactly once")
        require(try CompleteStyleUndoStore.shared.load()?.displayName == changed.displayName, "actual commit lost final record")
        require(try CompleteStyleUndoStore.shared.loadPending() == nil, "actual commit retained pending record")
        try CompleteStyleUndoStore.shared.begin(snapshot)
        CompleteStyleUndoStore.shared.discardPending()
        require(try CompleteStyleUndoStore.shared.loadPending() == nil, "actual discard retained pending record")
        try CompletePasscodeOriginalStore.shared.clear()
        try CompleteStyleUndoStore.shared.clear()
        require(!CompleteStyleUndoStore.shared.hasSnapshot, "actual clear retained Undo")
        require(try Data(contentsOf: current.appendingPathComponent("StorageVersion")) == marker, "actual clear removed authority")
        for record in Record.allCases {
            require(try EagleStyleRecoveryFileReader.readDataIfPresent(at: store().url(for: record)) == nil,
                    "actual clear reimported a legacy record")
        }
        require(try signature(legacy) == before, "actual stores changed retained legacy originals")
        print("PASS: actual stores begin/commit/save/discard/clear through production adapter retain authority and first originals")
    }

    static func asyncPreparation() async throws {
        try clean()
        let bytes = try recordBytes(format: .xml)
        try seed(bytes, in: legacy)
        let manager = RecoveryAsyncFixture.manager
        let publications = RecoveryPublicationCount()
        let storage = EagleStyleRecoveryStorage(
            applicationSupportDirectory: root, fileManager: manager,
            publication: { source, destination in
                publications.increment()
                try EagleStyleRecoveryStorage.publishExclusively(source, to: destination)
            }
        )
        storeAdapter = storage
        storage.prewarmLegacyImportIfPresent()
        let first = Task { try await storage.prepareInBackground() }
        let second = Task { try await storage.prepareInBackground() }
        await Task.detached { RecoveryAsyncFixture.manager.waitUntilEntered() }.value
        do {
            _ = try storage.url(for: .lastChange)
            preconditionFailure("FAIL: synchronous URL blocked or bypassed in-flight import")
        } catch let error as EagleStyleRecoveryReadError {
            require((error.underlying as NSError).code == 3,
                    "in-flight migration did not return a retryable error")
        }
        require(!fm.fileExists(atPath: current.path), "in-flight migration published early")
        tagged { _ = try CompleteStyleUndoStore.shared.load() }
        require(try Data(contentsOf: path(.lastChange, in: legacy)) == bytes[.lastChange],
                "blocked Restore changed the legacy Undo source")
        manager.proceed.signal()
        try await first.value
        try await second.value
        require(manager.observedWorkerReads > 0,
                "legacy import ran on the main thread")
        require(publications.count == 1, "concurrent async preparations duplicated publication")
        for record in Record.allCases {
            require(try Data(contentsOf: storage.url(for: record)) == bytes[record],
                    "async import changed a legacy record")
            require(try Data(contentsOf: path(record, in: legacy)) == bytes[record],
                    "async import changed its source")
        }
        require(try CompleteStyleUndoStore.shared.load()?.transactionID == snapshot.transactionID,
                "Restore retry could not read the imported Undo")
        require(try CompletePasscodeOriginalStore.shared.load()?.first?.data == original.first?.data,
                "Restore retry could not read imported Passcode originals")
        try CompleteStyleUndoStore.shared.clear()
        require(try CompleteStyleUndoStore.shared.load() == nil,
                "Restore retry could not clear validated Eagle Undo")
        require(try Data(contentsOf: path(.lastChange, in: legacy)) == bytes[.lastChange],
                "Restore retry changed the retained legacy Undo")
        try noOwnedStages()

        let largeSupport = root.appendingPathComponent("large-on-demand", isDirectory: true)
        let largeLegacy = largeSupport.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        let largeCurrent = largeSupport.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
        try fm.createDirectory(at: largeLegacy, withIntermediateDirectories: true)
        var largeSnapshot = snapshot
        largeSnapshot.cardFile = CompleteStyleFileSnapshot(
            path: "/cache/card.png", data: Data(repeating: 0x7f, count: 17 * 1_024 * 1_024)
        )
        let largeBytes = try encode(largeSnapshot)
        require(largeBytes.count > 16 * 1_024 * 1_024,
                "on-demand fixture did not exceed launch budget")
        let largeSource = largeLegacy.appendingPathComponent(Record.lastChange.rawValue)
        try largeBytes.write(to: largeSource)
        let largeStorage = EagleStyleRecoveryStorage(applicationSupportDirectory: largeSupport)
        largeStorage.prewarmLegacyImportIfPresent()
        require(!fm.fileExists(atPath: largeCurrent.path),
                "large legacy import started during app-launch prewarm")
        do {
            _ = try largeStorage.url(for: .lastChange)
            preconditionFailure("FAIL: large main-thread import blocked instead of deferring")
        } catch let error as EagleStyleRecoveryReadError {
            require((error.underlying as NSError).code == 3,
                    "large first action did not receive retryable import error")
        }
        try await largeStorage.prepareInBackground()
        require(try Data(contentsOf: largeCurrent.appendingPathComponent(Record.lastChange.rawValue)) == largeBytes,
                "on-demand import changed large source bytes")
        require(try Data(contentsOf: largeSource) == largeBytes,
                "on-demand import changed legacy large source")

        let tripleSupport = root.appendingPathComponent("three-large", isDirectory: true)
        let tripleLegacy = tripleSupport.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        let tripleCurrent = tripleSupport.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
        let image = Data(repeating: 0x5a, count: 9 * 1_024 * 1_024)
        var triple = snapshot
        triple.cardFile = CompleteStyleFileSnapshot(path: "/cache/card.png", data: image)
        let tripleBytes: [Record: Data] = [
            .lastChange: try encode(triple, format: .xml),
            .pendingChange: try encode(triple),
            .originalPasscode: try encode([
                CompleteStyleFileSnapshot(path: "/cache/東京/0.png", data: image)
            ])
        ]
        require(tripleBytes.values.allSatisfy { $0.count > 8 * 1_024 * 1_024 },
                "three-record fixture did not exercise private scratch copies")
        try seed(tripleBytes, in: tripleLegacy)
        let failing = EagleStyleRecoveryStorage(applicationSupportDirectory: tripleSupport,
                                                  publication: { _, _ in throw CocoaError(.fileWriteUnknown) })
        do {
            try await failing.prepareInBackground()
            preconditionFailure("FAIL: failed three-record publication was accepted")
        } catch is EagleStyleRecoveryReadError {}
        require(!fm.fileExists(atPath: tripleCurrent.path),
                "interrupted three-record migration published authority")
        let tripleStorage = EagleStyleRecoveryStorage(applicationSupportDirectory: tripleSupport)
        try await tripleStorage.prepareInBackground()
        for record in Record.allCases {
            require(try Data(contentsOf: tripleStorage.url(for: record)) == tripleBytes[record],
                    "three-record retry changed raw legacy bytes")
            require(try Data(contentsOf: tripleLegacy.appendingPathComponent(record.rawValue)) == tripleBytes[record],
                    "three-record retry changed legacy source")
        }
        let tripleStages = try fm.contentsOfDirectory(at: tripleSupport, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(".EagleCompleteStyles-import-") }
        require(tripleStages.isEmpty, "three-record retry left owned stages")

        let sparseSupport = root.appendingPathComponent("sparse-legacy", isDirectory: true)
        let sparseLegacy = sparseSupport.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        try fm.createDirectory(at: sparseLegacy, withIntermediateDirectories: true)
        let sparse = sparseLegacy.appendingPathComponent(Record.lastChange.rawValue)
        let descriptor = Darwin.open(sparse.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        require(descriptor >= 0, "sparse legacy fixture could not open")
        require(Darwin.ftruncate(descriptor, 1_024 * 1_024 * 1_024 + 1) == 0,
                "sparse legacy fixture could not size")
        _ = Darwin.close(descriptor)
        let sparseStorage = EagleStyleRecoveryStorage(applicationSupportDirectory: sparseSupport)
        do {
            try await sparseStorage.prepareInBackground()
            preconditionFailure("FAIL: sparse oversized legacy record was imported")
        } catch is EagleStyleRecoveryReadError {}
        require(!fm.fileExists(atPath: sparseSupport.appendingPathComponent("EagleCompleteStyles").path),
                "oversized sparse legacy record published authority")
        require(try fm.attributesOfItem(atPath: sparse.path)[.size] as? Int64 ==
                1_024 * 1_024 * 1_024 + 1, "oversized sparse legacy record changed")

        let damagedSupport = root.appendingPathComponent("damaged-large", isDirectory: true)
        let damagedLegacy = damagedSupport.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        try fm.createDirectory(at: damagedLegacy, withIntermediateDirectories: true)
        let damagedSource = damagedLegacy.appendingPathComponent(Record.lastChange.rawValue)
        let damagedBytes = Data(repeating: 0, count: 17 * 1_024 * 1_024)
        try damagedBytes.write(to: damagedSource)
        let damagedManager = RecoveryCountingFileManager()
        let damagedStorage = EagleStyleRecoveryStorage(
            applicationSupportDirectory: damagedSupport, fileManager: damagedManager
        )
        do {
            _ = try damagedStorage.url(for: .lastChange)
            preconditionFailure("FAIL: damaged large source was imported on main thread")
        } catch let error as EagleStyleRecoveryReadError {
            require((error.underlying as NSError).code == 3,
                    "first damaged import did not report work in progress")
        }
        do {
            try await damagedStorage.prepareInBackground()
            preconditionFailure("FAIL: damaged large source was accepted")
        } catch is EagleStyleRecoveryReadError {}
        let readsAfterFailure = damagedManager.count
        do {
            _ = try damagedStorage.url(for: .lastChange)
            preconditionFailure("FAIL: damaged large source was accepted on retry")
        } catch let error as EagleStyleRecoveryReadError {
            require((error.underlying as NSError).code != 3,
                    "persistent corruption was hidden as perpetual import in progress")
        }
        do {
            try await damagedStorage.prepareInBackground()
            preconditionFailure("FAIL: repeat damaged import was accepted")
        } catch is EagleStyleRecoveryReadError {}
        require(damagedManager.count == readsAfterFailure,
                "normal Styles/Guardian checks silently restarted a failed legacy import")
        require(!fm.fileExists(atPath: damagedSupport.appendingPathComponent("EagleCompleteStyles").path),
                "damaged legacy source published authority")
        require(try Data(contentsOf: damagedSource) == damagedBytes,
                "failed background import altered damaged source evidence")
        try largeBytes.write(to: damagedSource, options: .atomic)
        try await damagedStorage.prepareInBackground(retry: true)
        require(damagedManager.count > readsAfterFailure,
                "explicit Guardian Retry did not start a new import")
        require(try Data(contentsOf: damagedStorage.url(for: .lastChange)) == largeBytes,
                "explicit Retry after repair did not import valid legacy bytes")
        print("PASS: background import, blocked Restore/retry, 17 MiB on demand, three large XML, sparse/corrupt bounds")
    }
}

@main struct VerifyRecoveryStorage {
    @MainActor static func main() async throws {
        let mode = CommandLine.arguments[2]
        if mode == "suite" { try RecoveryStorageFixture.suite() }
        else if mode == "bounds" { try await RecoveryStorageFixture.bounds() }
        else if mode == "async-prepare" { try await RecoveryStorageFixture.asyncPreparation() }
        else if mode.hasPrefix("stores-") { try await RecoveryStorageFixture.storesPhase(mode) }
        else { try RecoveryStorageFixture.phase(mode) }
    }
}
