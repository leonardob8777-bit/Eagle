import Foundation

nonisolated final class PathDefaults: UserDefaults, @unchecked Sendable {
    var reads: [String] = []
    var writes: [String] = []
    var droppedWrites = 0
    override func object(forKey key: String) -> Any? { reads.append(key); return super.object(forKey: key) }
    override func stringArray(forKey key: String) -> [String]? { reads.append(key); return super.stringArray(forKey: key) }
    override func set(_ value: Any?, forKey key: String) {
        writes.append(key)
        if droppedWrites > 0 { droppedWrites -= 1; return }
        super.set(value, forKey: key)
    }
    func reset() { reads.removeAll(); writes.removeAll() }
}

@MainActor enum PathChecks {
    static let current = "eagle.completeStyles.wallpaperPaths"
    static let legacy = "lara.completeStyles.wallpaperPaths"
    static let neighbor = "eagle.fixture.neighbor"
    static let prefix = "eagle.style-wallpaper-paths.fixture."
    static let paths = ["/A", "/A", "", "/東京/Árbol", "../unmodified"]
    static var cases = 0
    static func require(_ value: @autoclosure () -> Bool, _ message: String) { precondition(value(), "FAIL: " + message) }
    static func equal(_ a: [String: Any], _ b: [String: Any]) -> Bool { NSDictionary(dictionary: a).isEqual(NSDictionary(dictionary: b)) }
    static func domain(_ d: UserDefaults, _ suite: String) -> [String: Any] { d.persistentDomain(forName: suite) ?? [:] }
    static func preserve(_ d: UserDefaults, _ suite: String, _ seed: [String: Any]) {
        require(equal(domain(d, suite).filter { $0.key != current }, seed.filter { $0.key != current }),
                "legacy or neighboring preferences changed")
    }
    static func withSuite(_ seed: [String: Any], _ body: (PathDefaults, String) -> Void) {
        let suite = prefix + UUID().uuidString
        let defaults = PathDefaults(suiteName: suite)!
        defaults.setPersistentDomain(seed, forName: suite); defaults.reset()
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults, suite); cases += 1
    }
    static var values: [Any?] {
        [nil, [String](), paths, "wrong", 17, ["/A", 1] as [Any], ["bad": "array"], Data([1, 2])]
    }
    static func differentialCases() {
        for value in values {
            var seed: [String: Any] = [neighbor: ["keep", "東京"]]; seed[legacy] = value
            withSuite(seed) { d, suite in
                let store = EagleStyleWallpaperPathStorage(defaults: d)
                require(d.reads.isEmpty && d.writes.isEmpty, "initialization accessed defaults")
                let expected = ReferenceWallpaperPaths(defaults: d).load(); d.reset()
                require(store.load() == expected, "migration changed the original getter result")
                require(d.writes == [current] && d.stringArray(forKey: current) == expected, "load did not migrate exactly once")
                preserve(d, suite, seed); d.reset()
                require(store.load() == expected && d.writes.isEmpty, "later load rewrote the current value")
            }
            for incoming in [[String](), ["/A", "/new", "/new"], [""], ["/東京/Árbol", "../other"]] {
                for remembering in [true, false] {
                    withSuite(seed) { d, suite in
                        withSuite(seed) { frozen, _ in
                            let expected = ReferenceWallpaperPaths(defaults: frozen)
                            let store = EagleStyleWallpaperPathStorage(defaults: d)
                            if remembering { expected.rememberWallpaperPaths(incoming); store.remember(incoming) }
                            else { expected.forgetWallpaperPaths(incoming); store.forget(incoming) }
                            require(d.writes == (incoming.isEmpty ? [] : [current]), "update used extra writes or migrated an empty operation")
                            if incoming.isEmpty { require(d.reads.isEmpty, "empty update read preferences") }
                            let actual = d.object(forKey: current) == nil
                                ? (d.stringArray(forKey: legacy) ?? []) : (d.stringArray(forKey: current) ?? [])
                            require(actual == expected.load(), "update changed frozen order, duplicates or removal semantics")
                            preserve(d, suite, seed)
                        }
                    }
                }
            }
        }
    }
    static func authorityCases() {
        for value in values.dropFirst() {
            let seed: [String: Any] = [legacy: ["/old"], current: value!, neighbor: "keep"]
            withSuite(seed) { d, suite in
                let expected = d.stringArray(forKey: current) ?? []; d.reset()
                let store = EagleStyleWallpaperPathStorage(defaults: d)
                require(store.load() == expected && d.writes.isEmpty, "current empty/corrupt value lost authority")
                require(equal(domain(d, suite), seed), "current read repaired or changed stored data")
                store.remember(["/new", "/new"])
                var remembered = expected
                if !remembered.contains("/new") { remembered.append("/new") }
                require(d.writes == [current] && store.load() == remembered, "current update merged stale legacy data")
                store.forget(["/new"])
                require(store.load() == expected.filter { $0 != "/new" }, "forget altered unrelated current paths")
                preserve(d, suite, seed)
            }
        }
    }
    static func lifecycleCases() {
        let seed: [String: Any] = [legacy: paths, neighbor: "keep"]
        withSuite(seed) { d, suite in
            let store = EagleStyleWallpaperPathStorage(defaults: d)
            store.clear()
            require(d.writes == [current] && d.reads.isEmpty, "clear read/imported legacy before writing")
            require(d.stringArray(forKey: current) == [], "clear removed the empty sentinel")
            require(EagleStyleWallpaperPathStorage(defaults: UserDefaults(suiteName: suite)!).load().isEmpty,
                    "recreating storage revived cleared legacy paths")
            preserve(d, suite, seed)
        }
        withSuite(seed) { d, suite in
            let store = EagleStyleWallpaperPathStorage(defaults: d)
            d.droppedWrites = 1
            require(store.load() == paths && d.object(forKey: current) == nil, "discarded migration hid legacy data")
            require(store.load() == paths && d.writes == [current, current], "missing migration write did not retry")
            d.set(["/live", "/live"], forKey: current); d.reset()
            require(store.load() == ["/live", "/live"] && d.writes.isEmpty, "reads cached or normalized current paths")
            store.forget(["/live"])
            require(store.load().isEmpty, "forget failed to remove all duplicate matches")
            preserve(d, suite, seed)
        }
        withSuite(seed) { first, _ in
            withSuite([current: ["/other"]]) { second, secondSuite in
                let before = domain(second, secondSuite)
                let store = EagleStyleWallpaperPathStorage(defaults: first)
                store.remember(["/new"]); store.clear()
                require(EagleStyleWallpaperPathStorage(defaults: second).load() == ["/other"], "suites shared paths")
                require(equal(domain(second, secondSuite), before), "one suite changed another")
            }
        }
    }
    static func process(_ stage: String, suite: String) {
        require(suite.hasPrefix(prefix), "refusing a nonfixture suite")
        let d = UserDefaults(suiteName: suite)!
        if stage == "cleanup" { d.removePersistentDomain(forName: suite); _ = d.synchronize(); return }
        let store = EagleStyleWallpaperPathStorage(defaults: d)
        if stage == "migrate" {
            d.setPersistentDomain([legacy: paths, neighbor: "keep"], forName: suite)
            require(store.load() == paths, "process import changed paths")
        } else if stage == "remember-and-forget" {
            require(d.stringArray(forKey: current) == paths && store.load() == paths, "new process lost migrated paths")
            store.remember(["/new", "/new"]); store.forget(["/A"])
            require(store.load() == ["", "/東京/Árbol", "../unmodified", "/new"], "process updates changed path semantics")
        } else if stage == "clear" {
            require(store.load() == ["", "/東京/Árbol", "../unmodified", "/new"], "new process lost later updates")
            store.clear()
        } else if stage == "reload-empty" {
            require(d.stringArray(forKey: current) == [] && store.load().isEmpty, "new process revived cleared legacy paths")
        } else { preconditionFailure("Unknown fixture stage") }
        require(d.stringArray(forKey: legacy) == paths && d.string(forKey: neighbor) == "keep", "process changed legacy or neighbors")
        require(d.synchronize(), "fixture preferences failed to synchronize")
        print("PASS: wallpaper path process stage \(stage)")
    }
}

@main enum WallpaperPathMain {
    @MainActor static func main() {
        if CommandLine.arguments.count == 3 { PathChecks.process(CommandLine.arguments[1], suite: CommandLine.arguments[2]); return }
        PathChecks.differentialCases(); PathChecks.authorityCases(); PathChecks.lifecycleCases()
        print("PASS: \(PathChecks.cases) isolated wallpaper-path suites; frozen helper parity, migration, current priority, empty operations, clear, retry, live reads and isolation")
    }
}
