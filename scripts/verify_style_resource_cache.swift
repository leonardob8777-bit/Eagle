import CryptoKit
import Darwin
import Foundation

nonisolated final class CacheFiles: FileManager, @unchecked Sendable {
    enum LinkMode { case normal, fail, secondFailure, winner(Data) }
    var mode = LinkMode.normal
    var links = 0
    override func linkItem(at source: URL, to destination: URL) throws {
        links += 1
        switch mode {
        case .normal: break
        case .fail: throw CocoaError(.fileWriteNoPermission)
        case .secondFailure: if links == 2 { throw CocoaError(.fileWriteNoPermission) }
        case .winner(let data):
            if links == 1 {
                let other = destination.deletingLastPathComponent()
                let stem = destination.deletingPathExtension().lastPathComponent
                try data.write(to: other.appendingPathComponent(stem + ".resource"), options: .withoutOverwriting)
                try CacheChecks.hash(data).write(to: other.appendingPathComponent(stem + ".sha256"), atomically: true, encoding: .utf8)
            }
        }
        try super.linkItem(at: source, to: destination)
    }
}

nonisolated final class CacheDefaults: UserDefaults, @unchecked Sendable {
    var dropWrites = false
    override func set(_ value: Any?, forKey key: String) {
        if !dropWrites { super.set(value, forKey: key) }
    }
}

@MainActor enum CacheChecks {
    static let fm = FileManager.default
    static let url = URL(string: "https://example.invalid/東京/package.passthm?value=1")!
    static let otherURL = URL(string: "https://example.invalid/other.tendies")!
    static let payload = Data([0, 1, 2, 255, 42, 43])
    static let neighbor = Data("keep-recovery-and-neighbors".utf8)
    static let global = "eagle.completeStyles.cacheMigration.cleared"
    static let prefix = "eagle.completeStyles.cacheMigration.handled."
    static let suitePrefix = "eagle.style-resource-cache.fixture."
    static var cases = 0
    static func makeCache(
        _ root: URL, _ defaults: UserDefaults, fileManager: FileManager = .default
    ) -> EagleStyleResourceCache {
        EagleStyleResourceCache(
            cachesDirectory: root, defaults: defaults, fileManager: fileManager,
            retirementDirectory: root.appendingPathComponent("ApplicationSupport", isDirectory: true)
        )
    }
    nonisolated static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func key(_ url: URL) -> String { hash(Data(url.absoluteString.utf8)) }
    static func paths(_ root: URL, legacy: Bool, url: URL = url) -> (data: URL, digest: URL) {
        let folder = root.appendingPathComponent(legacy ? "LaraCompleteStyles" : "EagleCompleteStyles")
        return (folder.appendingPathComponent(key(url) + ".resource"), folder.appendingPathComponent(key(url) + ".sha256"))
    }
    static func record(_ root: URL, url: URL = url) -> URL {
        root.appendingPathComponent("EagleCompleteStyles/").appendingPathComponent(key(url) + ".entry")
    }
    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) {
        do { let result = try value(); precondition(result, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }
    static func put(_ data: Data, at url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    static func pair(_ root: URL, legacy: Bool = true, url: URL = url, data: Data = payload) throws {
        let target = paths(root, legacy: legacy, url: url)
        try put(data, at: target.data); try put(Data(hash(data).utf8), at: target.digest)
    }
    static func preserved(_ root: URL, url: URL = url, data: Data = payload) throws {
        let old = paths(root, legacy: true, url: url)
        require(try Data(contentsOf: old.data) == data, "legacy payload changed")
        require(try String(contentsOf: old.digest, encoding: .utf8) == hash(data), "legacy digest changed")
        require(try Data(contentsOf: root.appendingPathComponent("neighbor.bin")) == neighbor, "cache neighbor changed")
        require(try Data(contentsOf: root.appendingPathComponent("ApplicationSupport/LaraCompleteStyles/OriginalPasscode.plist")) == neighbor, "recovery file changed")
    }
    static func noStaging(_ root: URL) throws {
        let folder = root.appendingPathComponent("EagleCompleteStyles")
        if fm.fileExists(atPath: folder.path) {
            require(try fm.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasPrefix(".migration-") }, "staging directory escaped cleanup")
        }
    }
    static func scratch(_ base: URL, seed: [String: Any] = [:], _ body: (URL, CacheDefaults) throws -> Void) throws {
        let root = base.appendingPathComponent(UUID().uuidString)
        let suite = suitePrefix + UUID().uuidString
        let defaults = CacheDefaults(suiteName: suite)!
        defaults.setPersistentDomain(seed, forName: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
        try put(neighbor, at: root.appendingPathComponent("neighbor.bin"))
        try put(neighbor, at: root.appendingPathComponent("ApplicationSupport/LaraCompleteStyles/OriginalPasscode.plist"))
        try body(root, defaults); try noStaging(root); cases += 1
    }
    static func run(_ base: URL) throws {
        try scratch(base) { root, defaults in
            let support = root.appendingPathComponent("ApplicationSupport")
            try fm.removeItem(at: support)
            try pair(root)
            let cache = makeCache(root, defaults)
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "fresh install without Application Support could not import legacy cache")
            require(!fm.fileExists(atPath: support.path),
                    "legacy lookup created a retirement directory on a fresh install")
            try put(neighbor, at: support.appendingPathComponent("LaraCompleteStyles/OriginalPasscode.plist"))
            try preserved(root)
        }
        try scratch(base) { root, defaults in
            let reference = try ReferenceCache(directory: root.appendingPathComponent("LaraCompleteStyles"))
            try reference.save(payload, for: url)
            let expected = reference.paths(url)
            require(expected.data == paths(root, legacy: true).data, "URL key changed")
            let cache = makeCache(root, defaults)
            require(cache.verifiedData(for: url, maximumSize: payload.count) == reference.read(url), "verified import differs from frozen lookup")
            let current = paths(root, legacy: false)
            require(try Data(contentsOf: current.data) == payload && Data(contentsOf: current.digest) == Data(hash(payload).utf8), "migration changed payload/digest bytes")
            try preserved(root)
            let replacement = Data([9, 8, 7])
            try cache.store(replacement, for: url)
            require(cache.verifiedData(for: url, maximumSize: 3) == replacement, "stored cache failed readback")
            try preserved(root)
        }
        for kind in ["wrong-digest", "missing-digest", "missing-data", "empty", "oversized", "symlink"] {
            try scratch(base) { root, defaults in
                try pair(root)
                let old = paths(root, legacy: true)
                switch kind {
                case "wrong-digest": try Data("wrong".utf8).write(to: old.digest)
                case "missing-digest": try fm.removeItem(at: old.digest)
                case "missing-data": try fm.removeItem(at: old.data)
                case "empty": try pair(root, data: Data())
                case "symlink":
                    let backing = root.appendingPathComponent("backing.bin"); try put(payload, at: backing)
                    try fm.removeItem(at: old.data); try fm.createSymbolicLink(at: old.data, withDestinationURL: backing)
                default: break
                }
                let cache = makeCache(root, defaults)
                require(cache.verifiedData(for: url, maximumSize: kind == "oversized" ? 1 : 100) == nil, "invalid legacy pair became a cache hit")
                require(!fm.fileExists(atPath: paths(root, legacy: false).data.path), "invalid pair was published")
            }
        }
        for kind in ["valid", "corrupt", "partial", "symlink"] {
            try scratch(base) { root, defaults in
                try pair(root)
                let current = paths(root, legacy: false)
                switch kind {
                case "valid": try pair(root, legacy: false, data: Data([6]))
                case "corrupt": try pair(root, legacy: false); try Data("bad".utf8).write(to: current.digest)
                case "partial": try put(payload, at: current.data)
                default:
                    try fm.createDirectory(at: current.data.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.createSymbolicLink(at: current.data, withDestinationURL: root.appendingPathComponent("absent.bin"))
                }
                let cache = makeCache(root, defaults)
                require(cache.verifiedData(for: url, maximumSize: 100) == (kind == "valid" ? Data([6]) : nil), "canonical authority fell back to legacy")
                try preserved(root)
                try fm.removeItem(at: current.data.deletingLastPathComponent())
                require(makeCache(root, defaults).verifiedData(for: url, maximumSize: 100) == nil, "eviction revived handled legacy cache")
            }
        }
        for clearing in [false, true] {
            try scratch(base) { root, defaults in
                try pair(root); try pair(root, url: otherURL)
                let cache = makeCache(root, defaults)
                if clearing { require(cache.clear(), "global clear failed") }
                else { require(cache.remove(url), "individual remove failed") }
                require(cache.verifiedData(for: url, maximumSize: 100) == nil, "remove/clear before first lookup revived legacy")
                require(cache.verifiedData(for: otherURL, maximumSize: 100) == (clearing ? nil : payload), "per-resource removal retired unrelated resources or global clear failed")
                try? fm.removeItem(at: root.appendingPathComponent("EagleCompleteStyles"))
                require(makeCache(root, defaults).verifiedData(for: url, maximumSize: 100) == nil, "recreated cache forgot retirement")
                try preserved(root); try preserved(root, url: otherURL)
            }
        }
        try scratch(base) { root, defaults in
            let cache = makeCache(root, defaults)
            let current = paths(root, legacy: false)
            let occupied = [record(root), current.data, current.digest]
            for path in occupied {
                try put(neighbor, at: path.appendingPathComponent("foreign.txt"))
            }
            require(!cache.remove(url), "directory occupant removal reported success")
            for path in occupied {
                require(try Data(contentsOf: path.appendingPathComponent("foreign.txt")) == neighbor,
                        "per-resource remove descended into a directory occupant")
            }
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "directory occupant became a cache hit")
        }
        try scratch(base) { root, defaults in
            let cache = makeCache(root, defaults)
            try cache.store(payload, for: url)
            try pair(root, legacy: false, url: otherURL)
            let folder = root.appendingPathComponent("EagleCompleteStyles")
            let unrelated = folder.appendingPathComponent("unrelated.txt")
            let nested = folder.appendingPathComponent("unrelated/nested.txt")
            let occupied = folder.appendingPathComponent(key(otherURL) + ".entry/foreign.txt")
            let interrupted = folder.appendingPathComponent(".migration-" + UUID().uuidString)
            try put(neighbor, at: unrelated)
            try put(neighbor, at: nested)
            try put(neighbor, at: occupied)
            try put(payload, at: interrupted.appendingPathComponent("resource"))
            try put(Data(hash(payload).utf8), at: interrupted.appendingPathComponent("sha256"))
            require(!cache.clear(), "clear reported completion with a directory occupant")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil &&
                    cache.verifiedData(for: otherURL, maximumSize: 100) == nil,
                    "clear kept a recognized cache resource")
            require(!fm.fileExists(atPath: record(root).path) &&
                    !fm.fileExists(atPath: paths(root, legacy: false, url: otherURL).data.path) &&
                    !fm.fileExists(atPath: paths(root, legacy: false, url: otherURL).digest.path),
                    "clear left recognized cache files")
            for file in [unrelated, nested, occupied] {
                require(try Data(contentsOf: file) == neighbor,
                        "clear removed unrelated content or descended into a directory occupant")
            }
            require(!fm.fileExists(atPath: interrupted.path), "clear left an interrupted migration")
            try cache.store(Data([7]), for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == Data([7]),
                    "clear prevented new cache writes")
        }
        try scratch(base) { root, defaults in
            let cache = makeCache(root, defaults)
            try cache.store(payload, for: url)
            let folder = root.appendingPathComponent("EagleCompleteStyles")
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            require(!cache.clear(), "clear reported completion after unlink was denied")
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "failed clear damaged the previous cache entry")
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            require(cache.clear(), "retry after restoring directory access failed")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "retry left the previous cache entry readable")
        }
        try scratch(base) { root, defaults in
            let cache = makeCache(root, defaults)
            try pair(root)
            try cache.store(payload, for: url)
            let marker = root.appendingPathComponent("ApplicationSupport/.eagle-complete-styles-legacy-retired.v1")
            let neighborFile = root.appendingPathComponent("neighbor.bin")
            try fm.createSymbolicLink(at: marker, withDestinationURL: neighborFile)
            require(!cache.clear(), "clear accepted a linked retirement marker")
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "failed marker creation removed a current download")
            require(try Data(contentsOf: neighborFile) == neighbor,
                    "linked marker altered an unrelated file")
            try fm.removeItem(at: marker)
            require(cache.clear(), "clear could not retry after removing a linked marker")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "retry after linked marker revived legacy data")
            try cache.store(Data([7]), for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == Data([7]),
                    "retirement marker blocked later downloads")
        }
        try scratch(base) { root, defaults in
            try pair(root); try pair(root, url: otherURL)
            let cache = makeCache(root, defaults)
            try cache.store(payload, for: url)
            let support = root.appendingPathComponent("ApplicationSupport")
            for index in 0..<1024 {
                let retiredURL = URL(string: "https://example.invalid/retired/\(index)")!
                let marker = support.appendingPathComponent(
                    ".eagle-complete-styles-item-" + key(retiredURL) + ".v1"
                )
                try Data().write(to: marker, options: .withoutOverwriting)
            }
            require(!cache.remove(url), "bounded item retirement silently exceeded its limit")
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "full retirement index removed a current download")
            require(cache.verifiedData(for: otherURL, maximumSize: 100) == payload,
                    "full retirement index blocked another legacy resource")
            require(!fm.fileExists(atPath: support.appendingPathComponent(
                ".eagle-complete-styles-legacy-retired.v1").path),
                "full retirement index silently retired all legacy resources")
            try cache.store(Data([7]), for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == Data([7]),
                    "full retirement index blocked a new download")
            try preserved(root); try preserved(root, url: otherURL)
        }
        for occupant in ["item", "lock"] {
            for hardlink in [false, true] {
                try scratch(base) { root, defaults in
                    try pair(root)
                    let cache = makeCache(root, defaults)
                    try cache.store(payload, for: url)
                    let markerName = occupant == "item"
                        ? ".eagle-complete-styles-item-" + key(url) + ".v1"
                        : ".eagle-complete-styles-item.lock"
                    let marker = root.appendingPathComponent("ApplicationSupport/" + markerName)
                    let neighborFile = root.appendingPathComponent("neighbor.bin")
                    let linkedFile = root.appendingPathComponent("empty-hardlink-neighbor.bin")
                    if hardlink { try Data().write(to: linkedFile) }
                    let target = hardlink ? linkedFile : neighborFile
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                    if hardlink {
                        try fm.linkItem(at: target, to: marker)
                        var linked = stat()
                        let result = target.path.withCString {
                            Darwin.fstatat(AT_FDCWD, $0, &linked, AT_SYMLINK_NOFOLLOW)
                        }
                        require(result == 0 && linked.st_nlink == 2 && linked.st_size == 0,
                                "hardlink fixture did not isolate link count")
                    } else {
                        try fm.createSymbolicLink(at: marker, withDestinationURL: target)
                    }
                    require(!cache.remove(url), "linked \(occupant) marker allowed removal")
                    require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                            "linked \(occupant) marker removed a current download")
                    require(try Data(contentsOf: target) == (hardlink ? Data() : neighbor),
                            "linked \(occupant) marker altered another file")
                    try fm.removeItem(at: marker)
                    require(cache.remove(url), "remove did not recover after linked \(occupant) marker")
                    require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                            "retry after linked \(occupant) marker revived legacy data")
                    try preserved(root)
                }
            }
        }
        try scratch(base) { root, defaults in
            let cache = makeCache(root, defaults)
            try pair(root)
            try cache.store(payload, for: url)
            let support = root.appendingPathComponent("ApplicationSupport")
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path) }
            require(!cache.clear(), "clear reported success without a durable marker")
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "failed marker creation removed a current download")
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path)
            require(cache.clear(), "clear could not retry after storage became writable")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "retry after marker failure left the previous download")
        }
        try scratch(base) { root, defaults in
            try pair(root)
            let support = root.appendingPathComponent("ApplicationSupport")
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: support.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path) }
            let cache = makeCache(root, defaults)
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "blocked marker directory allowed legacy import")
            require(!cache.clear(), "blocked marker directory allowed clear to report success")
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path)
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "legacy import did not recover when marker directory became readable")
            try preserved(root)
        }
        try scratch(base) { root, defaults in
            let cache = makeCache(root, defaults)
            try pair(root)
            try cache.store(payload, for: url)
            let support = root.appendingPathComponent("ApplicationSupport")
            let retained = root.appendingPathComponent("retained-support")
            try fm.moveItem(at: support, to: retained)
            try fm.createSymbolicLink(at: support, withDestinationURL: retained)
            require(!cache.clear(), "linked Application Support was accepted as marker owner")
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "linked marker directory caused current cache deletion")
            require(!fm.fileExists(atPath: retained.appendingPathComponent(
                ".eagle-complete-styles-legacy-retired.v1").path),
                "linked marker directory wrote outside its intended location")
            try fm.removeItem(at: support)
            try fm.moveItem(at: retained, to: support)
            require(cache.clear(), "clear could not retry after restoring Application Support")
            try preserved(root)
        }
        for marker in [global, prefix + key(url)] {
            try scratch(base, seed: [marker: "malformed-but-present"]) { root, defaults in
                try pair(root)
                require(makeCache(root, defaults).verifiedData(for: url, maximumSize: 100) == nil, "present migration marker was ignored")
                require(defaults.string(forKey: marker) == "malformed-but-present", "marker was rewritten")
                if marker == global {
                    require(fm.fileExists(atPath: root.appendingPathComponent(
                        "ApplicationSupport/.eagle-complete-styles-legacy-retired.v1").path),
                        "old global clear preference was not backfilled durably")
                }
                try preserved(root)
            }
        }
        try scratch(base) { root, defaults in
            try pair(root); try pair(root, url: otherURL)
            defaults.dropWrites = true
            let cache = makeCache(root, defaults)
            require(cache.verifiedData(for: url, maximumSize: 100) == payload, "discarded marker write hid a verified import")
            require(cache.remove(url), "individual retirement failed when preferences were dropped")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil, "discarded marker write revived a removed resource in-process")
            cache.clear()
            require(cache.verifiedData(for: otherURL, maximumSize: 100) == nil, "discarded clear marker revived an untouched resource in-process")
            try preserved(root); try preserved(root, url: otherURL)
        }
        for mode in [CacheFiles.LinkMode.fail, .secondFailure, .winner(Data([4, 5]))] {
            try scratch(base) { root, defaults in
                try pair(root)
                let injected = CacheFiles(); injected.mode = mode
                let cache = makeCache(root, defaults, fileManager: injected)
                let value = cache.verifiedData(for: url, maximumSize: 100)
                switch mode {
                case .winner: require(value == Data([4, 5]), "competing valid pair was overwritten or ignored")
                default: require(value == nil, "failed import was reported as a hit")
                }
                try preserved(root)
                try? fm.removeItem(at: root.appendingPathComponent("EagleCompleteStyles"))
                require(makeCache(root, defaults).verifiedData(for: url, maximumSize: 100) == nil, "failed/competing import remained eligible later")
            }
        }
        try scratch(base) { root, defaults in
            try pair(root, legacy: false)
            let cache = makeCache(root, defaults)
            let replacement = Data([9, 8, 7])
            try cache.store(replacement, for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == replacement, "replacement record did not become authoritative")
            require(try Data(contentsOf: paths(root, legacy: false).data) == payload, "replacement changed the previous pair")
            let reloaded = makeCache(root, defaults)
            require(reloaded.verifiedData(for: url, maximumSize: 100) == replacement, "new record did not survive reinitialization")
            let second = Data([6, 5, 4, 3])
            try cache.store(second, for: url)
            require(reloaded.verifiedData(for: url, maximumSize: 100) == second, "existing record was not replaced")
            var damaged = try Data(contentsOf: record(root))
            damaged[damaged.count - 1] ^= 1
            try damaged.write(to: record(root), options: .atomic)
            require(reloaded.verifiedData(for: url, maximumSize: 100) == nil, "corrupt record revived older pair")
            require(cache.remove(url), "corrupt record removal failed")
            require(!fm.fileExists(atPath: record(root).path), "remove left the record behind")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil, "remove revived older bytes")
        }
        for existingRecord in [false, true] {
            try scratch(base) { root, defaults in
                let cache = makeCache(root, defaults)
                if existingRecord { try cache.store(payload, for: url) }
                else { try pair(root, legacy: false) }
                let folder = root.appendingPathComponent("EagleCompleteStyles")
                try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
                defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
                do { try cache.store(Data([9, 8, 7]), for: url); preconditionFailure("FAIL: replacement unexpectedly succeeded") } catch {}
                require(cache.verifiedData(for: url, maximumSize: 100) == payload, "failed replacement lost the previous verified entry")
                require(fm.fileExists(atPath: record(root).path) == existingRecord, "failed replacement published a new record")
            }
        }
        try scratch(base) { root, defaults in
            try pair(root)
            let cache = makeCache(root, defaults)
            let folder = root.appendingPathComponent("EagleCompleteStyles")
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            do { try cache.store(payload, for: url); preconditionFailure("FAIL: write unexpectedly succeeded") } catch {}
            require(!fm.fileExists(atPath: paths(root, legacy: false).data.path) && !fm.fileExists(atPath: paths(root, legacy: false).digest.path), "failed store left a usable pair")
            try preserved(root)
        }
    }
    static func process(_ stage: String, root: URL, suite: String) throws {
        require(suite.hasPrefix(suitePrefix), "refusing nonfixture defaults")
        let defaults: UserDefaults
        if stage == "clear-drop" || stage == "remove-drop" {
            let lossy = CacheDefaults(suiteName: suite)!
            lossy.dropWrites = true
            defaults = lossy
        } else {
            defaults = UserDefaults(suiteName: suite)!
        }
        if stage == "cleanup" { defaults.removePersistentDomain(forName: suite); return }
        let cache = makeCache(root, defaults)
        if stage == "import" {
            try put(neighbor, at: root.appendingPathComponent("neighbor.bin"))
            try put(neighbor, at: root.appendingPathComponent("ApplicationSupport/LaraCompleteStyles/OriginalPasscode.plist"))
            try pair(root); try pair(root, url: otherURL)
            require(cache.verifiedData(for: url, maximumSize: 100) == payload, "process import failed")
        } else if stage == "remove-clear" {
            require(cache.verifiedData(for: url, maximumSize: 100) == payload, "process cache readback failed")
            require(cache.remove(url), "process remove failed")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil, "remove revived old bytes")
            cache.clear()
            try fm.removeItem(at: root.appendingPathComponent("EagleCompleteStyles"))
        } else if stage == "reload" {
            require(cache.verifiedData(for: url, maximumSize: 100) == nil && cache.verifiedData(for: otherURL, maximumSize: 100) == nil, "process restart/eviction revived legacy cache")
            try cache.store(Data([7]), for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == Data([7]), "clear prevented new downloads from being cached")
        } else if stage == "clear-drop" {
            try put(neighbor, at: root.appendingPathComponent("neighbor.bin"))
            try put(neighbor, at: root.appendingPathComponent("ApplicationSupport/LaraCompleteStyles/OriginalPasscode.plist"))
            try pair(root); try pair(root, url: otherURL)
            require(cache.clear(), "clear failed before a preferences write was dropped")
            require(defaults.object(forKey: global) == nil, "fixture did not drop preferences writes")
            let marker = root.appendingPathComponent("ApplicationSupport/.eagle-complete-styles-legacy-retired.v1")
            let markerAttributes = try fm.attributesOfItem(atPath: marker.path)
            require(fm.fileExists(atPath: marker.path) &&
                    (markerAttributes[.size] as? NSNumber)?.intValue == 0,
                    "durable marker was not created in Application Support")
            require(!fm.fileExists(atPath: root.appendingPathComponent(
                "EagleCompleteStyles/.eagle-complete-styles-legacy-retired.v1").path),
                "retirement marker was placed in evictable Caches")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "legacy data returned during the clear process")
        } else if stage == "reload-drop" {
            require(cache.verifiedData(for: url, maximumSize: 100) == nil &&
                    cache.verifiedData(for: otherURL, maximumSize: 100) == nil,
                    "legacy cache reappeared after preferences lost the clear marker")
            try cache.store(Data([7]), for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == Data([7]),
                    "durable retirement blocked a new download")
        } else if stage == "remove-drop" {
            try put(neighbor, at: root.appendingPathComponent("neighbor.bin"))
            try put(neighbor, at: root.appendingPathComponent("ApplicationSupport/LaraCompleteStyles/OriginalPasscode.plist"))
            try pair(root); try pair(root, url: otherURL)
            require(cache.remove(url), "individual marker was not committed before removal")
            let marker = root.appendingPathComponent(
                "ApplicationSupport/.eagle-complete-styles-item-" + key(url) + ".v1"
            )
            require(fm.fileExists(atPath: marker.path),
                    "individual retirement marker was not stored in Application Support")
            require(!fm.fileExists(atPath: root.appendingPathComponent(
                "ApplicationSupport/.eagle-complete-styles-legacy-retired.v1").path),
                "individual removal retired all legacy resources")
            require(defaults.object(forKey: prefix + key(url)) == nil,
                    "fixture did not discard the individual preference write")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "removed resource reappeared in the first process")
        } else if stage == "reload-removed" {
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "removed legacy resource reappeared after preferences lost its marker")
            require(cache.verifiedData(for: otherURL, maximumSize: 100) == payload,
                    "individual removal blocked migration of an unrelated legacy resource")
            try cache.store(Data([7]), for: url)
            require(cache.verifiedData(for: url, maximumSize: 100) == Data([7]),
                    "individual retirement blocked a new download")
        } else if stage == "lock-seed" {
            try put(neighbor, at: root.appendingPathComponent("neighbor.bin"))
            try put(neighbor, at: root.appendingPathComponent("ApplicationSupport/LaraCompleteStyles/OriginalPasscode.plist"))
            try pair(root); try pair(root, url: otherURL)
            try cache.store(payload, for: url)
        } else if stage == "hold-item-lock" {
            let lockPath = root.appendingPathComponent(
                "ApplicationSupport/.eagle-complete-styles-item.lock"
            )
            let fd = lockPath.path.withCString {
                Darwin.open($0, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            }
            require(fd >= 0, "fixture could not create item lock")
            var advisoryLock = flock()
            advisoryLock.l_type = Int16(F_WRLCK)
            advisoryLock.l_whence = Int16(SEEK_SET)
            require(Darwin.fcntl(fd, F_SETLK, &advisoryLock) == 0,
                    "fixture could not hold item lock")
            try Data().write(to: root.appendingPathComponent("lock-ready"))
            let deadline = Date().addingTimeInterval(10)
            while !fm.fileExists(atPath: root.appendingPathComponent("lock-release").path) &&
                    Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            require(fm.fileExists(atPath: root.appendingPathComponent("lock-release").path),
                    "fixture lock was not released")
            Darwin.close(fd)
        } else if stage == "remove-while-locked" {
            require(!cache.remove(url), "individual removal ignored another process lock")
            require(cache.verifiedData(for: url, maximumSize: 100) == payload,
                    "busy lock removed a current download")
        } else if stage == "remove-after-lock" {
            require(cache.remove(url), "individual removal did not recover after lock release")
            require(cache.verifiedData(for: url, maximumSize: 100) == nil,
                    "individual removal after lock release retained the resource")
        } else { preconditionFailure("Unknown fixture stage") }
        try preserved(root); try preserved(root, url: otherURL)
        require(defaults.synchronize(), "fixture preferences failed to synchronize")
        try noStaging(root)
        print("PASS: style cache process stage \(stage)")
    }
}

@main enum StyleCacheMain {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let root = URL(fileURLWithPath: args[2])
        if args[1] == "all" {
            try CacheChecks.run(root)
            print("PASS: \(CacheChecks.cases) scratch cache cases; frozen cache parity, verified lazy import, canonical authority, retirement, failures, neighbors and cleanup")
        } else { try CacheChecks.process(args[1], root: root, suite: args[3]) }
    }
}
