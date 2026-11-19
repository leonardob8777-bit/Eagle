import Foundation

// Presentation is injected only to expose relocalization. Both storage
// implementations and the six-pack catalog are compiled from real sources.
@MainActor enum EagleLocalization {
    static var language = "first-language"
    static func localized(_ key: String) -> String { language + ":" + key }
}

nonisolated final class RecordingDefaults: UserDefaults, @unchecked Sendable {
    var writes: [String] = []
    var droppedWrites = 0

    override func set(_ value: Any?, forKey defaultName: String) {
        writes.append(defaultName)
        if droppedWrites > 0 {
            droppedWrites -= 1
            return
        }
        super.set(value, forKey: defaultName)
    }
}

nonisolated struct Snapshot: Equatable {
    let name: String?
    let pack: String?
    let visual: String?

    @MainActor init(_ value: EagleActiveStyleStorage.Selection) {
        name = value.name; pack = value.packID; visual = value.visualPackID
    }
    @MainActor init(_ value: ReferenceActiveStyleStorage.Selection) {
        name = value.name; pack = value.packID; visual = value.visualPackID
    }
    init(name: String?, pack: String?, visual: String?) {
        self.name = name; self.pack = pack; self.visual = visual
    }
}

@MainActor enum Checks {
    static let canonical = "eagle.completeStyles.selection"
    static let legacyName = "lara.completeStyles.activeName"
    static let legacyPack = "lara.completeStyles.activePack"
    static let legacyVisual = "lara.completeStyles.activeVisualPack"
    static let neighbor = "eagle.fixture.neighbor"
    static let prefix = "eagle.active-style-migration.fixture."
    static var cases = 0

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), "FAIL: " + message)
    }

    static func same(_ first: [String: Any], _ second: [String: Any]) -> Bool {
        NSDictionary(dictionary: first).isEqual(NSDictionary(dictionary: second))
    }

    static func domain(_ defaults: UserDefaults, _ suite: String) -> [String: Any] {
        defaults.persistentDomain(forName: suite) ?? [:]
    }

    static func unchangedNeighbors(_ defaults: UserDefaults, _ suite: String, _ seed: [String: Any]) {
        require(same(domain(defaults, suite).filter { $0.key != canonical },
                     seed.filter { $0.key != canonical }), "legacy or neighboring preferences changed")
    }

    static func withSuite(_ seed: [String: Any], _ body: (RecordingDefaults, String) -> Void) {
        let suite = prefix + UUID().uuidString
        let defaults = RecordingDefaults(suiteName: suite)!
        defaults.setPersistentDomain(seed, forName: suite)
        defaults.writes.removeAll()
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults, suite)
        cases += 1
    }

    static func rawLegacy(_ defaults: UserDefaults) -> [String: String] {
        var values: [String: String] = [:]
        values["name"] = defaults.string(forKey: legacyName)
        values["packID"] = defaults.string(forKey: legacyPack)
        values["visualPackID"] = defaults.string(forKey: legacyVisual)
        return values
    }

    static func differentialCases() {
        require(CompleteStylePack.all.count == 6, "catalog test must cover all six production packs")
        let names: [String?] = [nil, "", "Mi mezcla · 東京"]
        let packs: [String?] = [nil, "", "future-pack"] + CompleteStylePack.all.map { Optional($0.id) }
        let visuals: [String?] = [nil, "", "custom-visual"]
        for name in names {
            for pack in packs {
                for visual in visuals {
                    var seed: [String: Any] = [neighbor: ["keep", "東京"]]
                    seed[legacyName] = name; seed[legacyPack] = pack; seed[legacyVisual] = visual
                    withSuite(seed) { defaults, suite in
                        let storage = EagleActiveStyleStorage(defaults: defaults)
                        require(defaults.writes.isEmpty, "initialization performed a write")
                        require(same(domain(defaults, suite), seed), "initialization changed stored data")
                        let reference = ReferenceActiveStyleStorage(defaults: defaults)
                        let expected = Snapshot(reference.load())
                        let copiedValues = rawLegacy(defaults)
                        require(Snapshot(storage.load()) == expected, "selection changed during legacy migration")
                        require(defaults.dictionary(forKey: canonical) as? [String: String] == copiedValues,
                                "inferred presentation values were persisted instead of raw legacy strings")
                        require(defaults.writes == [canonical], "migration did not use exactly one canonical write")
                        unchangedNeighbors(defaults, suite, seed)
                        defaults.writes.removeAll()
                        let restarted = EagleActiveStyleStorage(defaults: UserDefaults(suiteName: suite)!)
                        require(Snapshot(restarted.load()) == expected, "recreated store changed the migrated selection")
                        require(Snapshot(storage.load()) == expected && defaults.writes.isEmpty,
                                "subsequent loads rewrote or changed the selection")
                    }
                }
            }
        }
        for seed in [
            [legacyName: 37, legacyPack: "neon", legacyVisual: ["wrong"]],
            [legacyName: ["wrong"], legacyPack: "future-pack", legacyVisual: "valid"],
            [legacyName: Data([0, 1]), legacyPack: ["wrong"], legacyVisual: false],
        ] as [[String: Any]] {
            withSuite(seed) { defaults, suite in
                let reference = Snapshot(ReferenceActiveStyleStorage(defaults: defaults).load())
                let raw = rawLegacy(defaults)
                require(Snapshot(EagleActiveStyleStorage(defaults: defaults).load()) == reference,
                        "legacy malformed-value getter behavior changed")
                require(defaults.dictionary(forKey: canonical) as? [String: String] == raw,
                        "legacy getter results were not preserved")
                unchangedNeighbors(defaults, suite, seed)
            }
        }
    }

    static func authoritativeCases() {
        let legacy: [String: Any] = [legacyName: "Old", legacyPack: "obsidian", legacyVisual: "obsidian",
                                     neighbor: Data([1, 2, 3])]
        let values: [(Any, Snapshot)] = [
            ([String: String](), Snapshot(name: nil, pack: nil, visual: nil)),
            (["name": "", "packID": "", "visualPackID": ""], Snapshot(name: "", pack: "", visual: "")),
            (["name": "New", "packID": "future", "visualPackID": "visual"], Snapshot(name: "New", pack: "future", visual: "visual")),
            (["name": 1, "packID": "future", "visualPackID": "visual"], Snapshot(name: nil, pack: "future", visual: "visual")),
            (["name": "New", "packID": ["bad"], "visualPackID": "visual", "extra": 1], Snapshot(name: "New", pack: nil, visual: "visual")),
            (["name": false, "packID": "neon", "visualPackID": false],
             Snapshot(name: EagleLocalization.localized(CompleteStylePack.all.first { $0.id == "neon" }!.name), pack: "neon", visual: "neon")),
            ("invalid", Snapshot(name: nil, pack: nil, visual: nil)),
            (17, Snapshot(name: nil, pack: nil, visual: nil)),
            (["bad"], Snapshot(name: nil, pack: nil, visual: nil)),
            (Data([3, 4]), Snapshot(name: nil, pack: nil, visual: nil)),
        ]
        for (value, expected) in values {
            var seed = legacy; seed[canonical] = value
            withSuite(seed) { defaults, suite in
                let storage = EagleActiveStyleStorage(defaults: defaults)
                require(Snapshot(storage.load()) == expected, "canonical value did not remain authoritative")
                require(defaults.writes.isEmpty && same(domain(defaults, suite), seed),
                        "reading a canonical value rewrote it or neighboring state")
            }
        }
    }

    static func lifecycleCases() {
        let seed: [String: Any] = [legacyName: "Old", legacyPack: "obsidian", legacyVisual: "obsidian", neighbor: "keep"]
        withSuite(seed) { defaults, suite in
            let storage = EagleActiveStyleStorage(defaults: defaults)
            storage.save(name: "Saved before loading", packID: "custom", visualPackID: "visual")
            require(defaults.writes == [canonical], "save used legacy or multiple writes")
            require(Snapshot(storage.load()) == Snapshot(name: "Saved before loading", pack: "custom", visual: "visual"),
                    "save before load imported the older selection")
            unchangedNeighbors(defaults, suite, seed)
            storage.save(name: "", packID: "", visualPackID: "")
            require(Snapshot(storage.load()) == Snapshot(name: "", pack: "", visual: ""),
                    "saving empty strings converted them to absent fields")
            storage.save(name: nil, packID: "neon", visualPackID: nil)
            require(defaults.dictionary(forKey: canonical) as? [String: String] == ["packID": "neon"],
                    "replacement kept fields cleared by a partial selection")
            let inferredName = EagleLocalization.localized(CompleteStylePack.all.first { $0.id == "neon" }!.name)
            require(Snapshot(storage.load()) == Snapshot(name: inferredName, pack: "neon", visual: "neon"),
                    "saving a pack-only selection changed inference")
            storage.save(name: nil, packID: nil, visualPackID: nil)
            require(defaults.dictionary(forKey: canonical)?.isEmpty == true, "clear removed the empty migration sentinel")
            let recreated = EagleActiveStyleStorage(defaults: UserDefaults(suiteName: suite)!)
            require(Snapshot(recreated.load()) == Snapshot(name: nil, pack: nil, visual: nil), "clear resurrected legacy state")
            unchangedNeighbors(defaults, suite, seed)
        }
        withSuite([legacyPack: "neon"]) { defaults, suite in
            let storage = EagleActiveStyleStorage(defaults: defaults)
            EagleLocalization.language = "language-A"
            let first = storage.load()
            EagleLocalization.language = "language-B"
            let second = storage.load()
            require(first.name != second.name, "migration froze a localized inferred name")
            require(Snapshot(second) == Snapshot(ReferenceActiveStyleStorage(defaults: defaults).load()),
                    "changing language changed inference behavior")
            require(defaults.dictionary(forKey: canonical) as? [String: String] == ["packID": "neon"],
                    "migration persisted inferred name or visual ID")
            unchangedNeighbors(defaults, suite, [legacyPack: "neon"])
        }
        withSuite(seed) { defaults, suite in
            defaults.droppedWrites = 1
            let storage = EagleActiveStyleStorage(defaults: defaults)
            let expected = Snapshot(ReferenceActiveStyleStorage(defaults: defaults).load())
            require(Snapshot(storage.load()) == expected, "dropped migration write hid legacy data")
            require(defaults.object(forKey: canonical) == nil, "fixture did not drop the first write")
            require(Snapshot(storage.load()) == expected, "migration retry changed selection")
            require(defaults.writes == [canonical, canonical], "missing canonical data did not retry the migration")
            unchangedNeighbors(defaults, suite, seed)
        }
        withSuite(seed) { first, _ in
            withSuite([canonical: ["name": "Other", "packID": "other"]]) { second, secondSuite in
                let secondBefore = domain(second, secondSuite)
                let firstStore = EagleActiveStyleStorage(defaults: first)
                let secondStore = EagleActiveStyleStorage(defaults: second)
                _ = firstStore.load()
                firstStore.save(name: nil, packID: nil, visualPackID: nil)
                require(Snapshot(secondStore.load()) == Snapshot(name: "Other", pack: "other", visual: nil),
                        "injected suites shared selections")
                require(same(domain(second, secondSuite), secondBefore), "one suite changed another suite")
            }
        }
    }

    static func processStage(_ stage: String, suite: String) {
        require(suite.hasPrefix(prefix), "refusing a nonfixture preference suite")
        let defaults = UserDefaults(suiteName: suite)!
        if stage == "cleanup" { defaults.removePersistentDomain(forName: suite); _ = defaults.synchronize(); return }
        let expected = Snapshot(name: "Persisted mix · 東京", pack: "future-pack", visual: "visual")
        if stage == "migrate" {
            defaults.setPersistentDomain([legacyName: expected.name!, legacyPack: expected.pack!, legacyVisual: expected.visual!, neighbor: "keep"], forName: suite)
            require(Snapshot(EagleActiveStyleStorage(defaults: defaults).load()) == expected, "process migration changed selection")
        } else if stage == "reload-and-clear" {
            let storage = EagleActiveStyleStorage(defaults: defaults)
            require(defaults.object(forKey: canonical) != nil && Snapshot(storage.load()) == expected,
                    "new process did not read the persisted canonical selection")
            defaults.set("changed legacy", forKey: legacyName)
            require(Snapshot(storage.load()) == expected, "later legacy updates overrode canonical selection")
            storage.save(name: nil, packID: nil, visualPackID: nil)
        } else if stage == "reload-empty" {
            require(defaults.dictionary(forKey: canonical)?.isEmpty == true, "empty sentinel did not persist across processes")
            require(Snapshot(EagleActiveStyleStorage(defaults: defaults).load()) == Snapshot(name: nil, pack: nil, visual: nil),
                    "new process resurrected legacy selection after clear")
            require(defaults.string(forKey: legacyName) == "changed legacy" && defaults.string(forKey: legacyPack) == expected.pack && defaults.string(forKey: legacyVisual) == expected.visual,
                    "migration or clear removed legacy data")
            require(defaults.string(forKey: neighbor) == "keep", "cross-process operations changed neighboring preferences")
        } else { preconditionFailure("Unknown fixture stage") }
        require(defaults.synchronize(), "fixture preference synchronization failed")
        print("PASS: process stage \(stage)")
    }

    @main enum Main {
        @MainActor static func main() {
            if CommandLine.arguments.count == 3 {
                Checks.processStage(CommandLine.arguments[1], suite: CommandLine.arguments[2])
                return
            }
            Checks.differentialCases()
            Checks.authoritativeCases()
            Checks.lifecycleCases()
            print("PASS: \(Checks.cases) isolated active-style cases; reference parity, canonical priority, corruption, clear, language changes, retry and suite isolation")
        }
    }
}
