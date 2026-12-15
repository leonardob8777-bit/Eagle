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
    static var validValues: [Any?] { [nil, [String](), paths] }
    static var invalidValues: [Any] {
        ["wrong", 17, ["/A", 1] as [Any], ["bad": "array"], Data([1, 2])]
    }
    static func differentialCases() {
        for value in validValues {
            var seed: [String: Any] = [neighbor: ["keep", "東京"]]; seed[legacy] = value
            withSuite(seed) { d, suite in
                let store = EagleStyleWallpaperPathStorage(defaults: d)
                require(d.reads.isEmpty && d.writes.isEmpty, "initialization accessed defaults")
                let expected = ReferenceWallpaperPaths(defaults: d).load(); d.reset()
                require((try! store.load()) == expected, "migration changed the original getter result")
                require(d.writes == [current] && d.stringArray(forKey: current) == expected, "load did not migrate exactly once")
                preserve(d, suite, seed); d.reset()
                require((try! store.load()) == expected && d.writes.isEmpty, "later load rewrote the current value")
            }
            for incoming in [[String](), ["/A", "/new", "/new"], [""], ["/東京/Árbol", "../other"]] {
                for remembering in [true, false] {
                    withSuite(seed) { d, suite in
                        withSuite(seed) { frozen, _ in
                            let expected = ReferenceWallpaperPaths(defaults: frozen)
                            let store = EagleStyleWallpaperPathStorage(defaults: d)
                            if remembering { expected.rememberWallpaperPaths(incoming); try! store.remember(incoming) }
                            else { expected.forgetWallpaperPaths(incoming); try! store.forget(incoming) }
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
        for value in [[String](), paths] {
            let seed: [String: Any] = [legacy: ["/old"], current: value, neighbor: "keep"]
            withSuite(seed) { d, suite in
                let expected = d.stringArray(forKey: current) ?? []; d.reset()
                let store = EagleStyleWallpaperPathStorage(defaults: d)
                require((try! store.load()) == expected && d.writes.isEmpty, "current value lost authority")
                require(equal(domain(d, suite), seed), "current read repaired or changed stored data")
                try! store.remember(["/new", "/new"])
                var remembered = expected
                if !remembered.contains("/new") { remembered.append("/new") }
                require(d.writes == [current] && (try! store.load()) == remembered, "current update merged stale legacy data")
                try! store.forget(["/new"])
                require((try! store.load()) == expected.filter { $0 != "/new" }, "forget altered unrelated current paths")
                preserve(d, suite, seed)
            }
        }
    }
    static func invalidCases() {
        for key in [current, legacy] {
            for value in invalidValues {
                let seed: [String: Any] = [key: value, neighbor: "keep"]
                withSuite(seed) { d, suite in
                    let store = EagleStyleWallpaperPathStorage(defaults: d)
                    require((try? store.load()) == nil, "malformed recovery paths were accepted")
                    require((try? store.remember(["/new"])) == nil,
                            "remember overwrote malformed recovery paths")
                    require((try? store.forget(["/old"])) == nil,
                            "forget overwrote malformed recovery paths")
                    require((try? store.clear()) == nil,
                            "clear erased malformed recovery paths")
                    require(d.writes.isEmpty && equal(domain(d, suite), seed),
                            "malformed recovery value or neighbor was changed")
                }
            }
        }
        withSuite([legacy: ["/old"], current: "wrong", neighbor: "keep"]) { d, suite in
            let seed = domain(d, suite)
            let store = EagleStyleWallpaperPathStorage(defaults: d)
            require((try? store.load()) == nil, "malformed current key lost authority")
            require((try? store.remember(["/new"])) == nil, "legacy value replaced malformed current key")
            require(equal(domain(d, suite), seed), "malformed current or legacy key was changed")
        }
        for currentValue in [[String](), ["/live"]] {
            withSuite([legacy: "wrong", current: currentValue, neighbor: "keep"]) { d, suite in
                let seed = domain(d, suite)
                let store = EagleStyleWallpaperPathStorage(defaults: d)
                require((try! store.load()) == currentValue && d.writes.isEmpty,
                        "valid current receipt was blocked by stale malformed legacy data")
                require(equal(domain(d, suite), seed), "current read changed stale legacy data")
            }
        }
        withSuite([current: ["/old"], neighbor: "keep"]) { d, suite in
            let seed = domain(d, suite)
            let store = EagleStyleWallpaperPathStorage(defaults: d)
            for operation in 0..<3 {
                d.droppedWrites = 1
                if operation == 0 {
                    require((try? store.remember(["/new"])) == nil, "dropped remember was accepted")
                } else if operation == 1 {
                    require((try? store.forget(["/old"])) == nil, "dropped forget was accepted")
                } else {
                    require((try? store.clear()) == nil, "dropped clear was accepted")
                }
                require(equal(domain(d, suite), seed), "dropped write changed recovery data")
            }
        }
    }
    static func lifecycleCases() {
        let seed: [String: Any] = [legacy: paths, neighbor: "keep"]
        withSuite(seed) { d, suite in
            let store = EagleStyleWallpaperPathStorage(defaults: d)
            try! store.clear()
            require(d.writes == [current] && d.reads.contains(legacy),
                    "clear did not validate the legacy receipt before writing one empty sentinel")
            require(d.stringArray(forKey: current) == [], "clear removed the empty sentinel")
            require((try! EagleStyleWallpaperPathStorage(defaults: UserDefaults(suiteName: suite)!).load()).isEmpty,
                    "recreating storage revived cleared legacy paths")
            preserve(d, suite, seed)
        }
        withSuite(seed) { d, suite in
            let store = EagleStyleWallpaperPathStorage(defaults: d)
            d.droppedWrites = 1
            require((try? store.load()) == nil && d.object(forKey: current) == nil, "discarded migration was accepted")
            require((try! store.load()) == paths && d.writes == [current, current], "missing migration write did not retry")
            d.set(["/live", "/live"], forKey: current); d.reset()
            require((try! store.load()) == ["/live", "/live"] && d.writes.isEmpty, "reads cached or normalized current paths")
            try! store.forget(["/live"])
            require((try! store.load()).isEmpty, "forget failed to remove all duplicate matches")
            preserve(d, suite, seed)
        }
        withSuite(seed) { first, _ in
            withSuite([current: ["/other"]]) { second, secondSuite in
                let before = domain(second, secondSuite)
                let store = EagleStyleWallpaperPathStorage(defaults: first)
                try! store.remember(["/new"]); try! store.clear()
                require((try! EagleStyleWallpaperPathStorage(defaults: second).load()) == ["/other"], "suites shared paths")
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
            require((try! store.load()) == paths, "process import changed paths")
        } else if stage == "remember-and-forget" {
            require(d.stringArray(forKey: current) == paths && (try! store.load()) == paths, "new process lost migrated paths")
            try! store.remember(["/new", "/new"]); try! store.forget(["/A"])
            require((try! store.load()) == ["", "/東京/Árbol", "../unmodified", "/new"], "process updates changed path semantics")
        } else if stage == "clear" {
            require((try! store.load()) == ["", "/東京/Árbol", "../unmodified", "/new"], "new process lost later updates")
            try! store.clear()
        } else if stage == "reload-empty" {
            require(d.stringArray(forKey: current) == [] && (try! store.load()).isEmpty, "new process revived cleared legacy paths")
        } else { preconditionFailure("Unknown fixture stage") }
        require(d.stringArray(forKey: legacy) == paths && d.string(forKey: neighbor) == "keep", "process changed legacy or neighbors")
        require(d.synchronize(), "fixture preferences failed to synchronize")
        print("PASS: wallpaper path process stage \(stage)")
    }
}

@main enum WallpaperPathMain {
    @MainActor static func main() {
        if CommandLine.arguments.count == 3 { PathChecks.process(CommandLine.arguments[1], suite: CommandLine.arguments[2]); return }
        PathChecks.differentialCases(); PathChecks.authorityCases(); PathChecks.invalidCases(); PathChecks.lifecycleCases()
        print("PASS: \(PathChecks.cases) isolated wallpaper-path suites; valid helper parity, corrupt-value rejection, readback, migration, clear, retry and isolation")
    }
}
