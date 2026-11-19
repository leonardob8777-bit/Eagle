import Foundation

nonisolated final class RecordingIconDefaults: UserDefaults, @unchecked Sendable {
    var writes: [String] = []
    var reads: [String] = []
    var droppedWrites = 0
    override func object(forKey key: String) -> Any? { reads.append(key); return super.object(forKey: key) }
    override func stringArray(forKey key: String) -> [String]? { reads.append(key); return super.stringArray(forKey: key) }
    override func dictionary(forKey key: String) -> [String: Any]? { reads.append(key); return super.dictionary(forKey: key) }
    override func string(forKey key: String) -> String? { reads.append(key); return super.string(forKey: key) }
    override func set(_ value: Any?, forKey key: String) {
        writes.append(key)
        if droppedWrites > 0 { droppedWrites -= 1; return }
        super.set(value, forKey: key)
    }
    func reset() { writes.removeAll(); reads.removeAll() }
}

@MainActor enum IconChecks {
    static let selected = "eagle.iconThemes.selectedThemes"
    static let overrides = "eagle.iconThemes.iconOverrides"
    static let oldSelected = "lara.iconThemes.selectedThemes"
    static let oldOverrides = "lara.iconThemes.iconOverrides"
    static let shape = "eagle.iconThemes.shape"
    static let pending = "lara.iconThemes.pendingFixup"
    static let neighbor = "eagle.fixture.neighbor"
    static let prefix = "eagle.icon-preference-migration.fixture."
    static let names = ["東京", "Árbol", "東京", ""]
    static let choices = ["test.app": "Árbol", "test.other": "東京", "test.empty": ""]
    static var cases = 0
    static func require(_ ok: @autoclosure () -> Bool, _ message: String) { precondition(ok(), "FAIL: " + message) }
    static func same(_ a: [String: Any], _ b: [String: Any]) -> Bool { NSDictionary(dictionary: a).isEqual(NSDictionary(dictionary: b)) }
    static func domain(_ d: UserDefaults, _ suite: String) -> [String: Any] { d.persistentDomain(forName: suite) ?? [:] }
    static func seed() -> [String: Any] {
        [oldSelected: names, oldOverrides: choices, shape: "future-rounded", pending: true, neighbor: ["keep", "東京"]]
    }
    static func neighbors(_ d: UserDefaults, _ suite: String, _ seed: [String: Any]) {
        require(same(domain(d, suite).filter { $0.key != selected && $0.key != overrides },
                     seed.filter { $0.key != selected && $0.key != overrides }), "legacy, shape, recovery or unrelated data changed")
    }
    static func withSuite(_ seed: [String: Any], _ body: (RecordingIconDefaults, String) -> Void) {
        let suite = prefix + UUID().uuidString
        let d = RecordingIconDefaults(suiteName: suite)!
        d.setPersistentDomain(seed, forName: suite); d.reset()
        defer { d.removePersistentDomain(forName: suite) }
        body(d, suite); cases += 1
    }
    static var selectionValues: [Any?] {
        [nil, [String](), names, ["", ""], "wrong", 17, ["valid", 1] as [Any], ["not": "array"], Data([0, 1])]
    }
    static var overrideValues: [Any?] {
        [nil, [String: String](), choices, ["": ""], ["valid": "yes", "invalid": 1] as [String: Any], ["wrong"], "wrong", Data([1, 2])]
    }
    static func differentialCases() {
        for selectedValue in selectionValues {
            for overrideValue in overrideValues {
                var data = seed(); data[oldSelected] = selectedValue; data[oldOverrides] = overrideValue
                withSuite(data) { d, suite in
                    let current = EagleIconThemePreferences(defaults: d)
                    require(d.reads.isEmpty && d.writes.isEmpty, "initialization touched defaults")
                    let reference = ReferenceIconThemePreferences(defaults: d)
                    let expectedNames = reference.selectedThemeNames
                    let expectedOverrides = reference.iconOverrides
                    d.reset()
                    require(current.selectedThemeNames == expectedNames, "legacy selection getter changed")
                    require(d.writes == [selected], "selection migration wrote another field")
                    require(!d.reads.contains(oldOverrides) && !d.reads.contains(overrides), "selection read overrides")
                    require(d.object(forKey: overrides) == nil, "selection migrated overrides")
                    require(current.iconOverrides == expectedOverrides, "legacy overrides strict getter changed")
                    require(d.writes == [selected, overrides], "migration did not write each field once")
                    require(d.stringArray(forKey: selected) == expectedNames, "order/duplicates/fallback not persisted")
                    require(d.dictionary(forKey: overrides) as? [String: String] == expectedOverrides, "strict overrides not persisted")
                    neighbors(d, suite, data); d.reset()
                    let recreated = EagleIconThemePreferences(defaults: UserDefaults(suiteName: suite)!)
                    require(recreated.selectedThemeNames == expectedNames && recreated.iconOverrides == expectedOverrides, "recreated values changed")
                    require(current.selectedThemeNames == expectedNames && current.iconOverrides == expectedOverrides && d.writes.isEmpty, "later loads rewrote selection")
                }
            }
        }
    }
    static func authorityCases() {
        for selectedValue in selectionValues.dropFirst() {
            for overrideValue in overrideValues.dropFirst() {
                var data = seed(); data[selected] = selectedValue; data[overrides] = overrideValue
                withSuite(data) { d, suite in
                    var frozenValues: [String: Any] = [:]
                    frozenValues[oldSelected] = selectedValue; frozenValues[oldOverrides] = overrideValue
                    withSuite(frozenValues) { frozen, _ in
                        let reference = ReferenceIconThemePreferences(defaults: frozen)
                        let current = EagleIconThemePreferences(defaults: d)
                        require(current.selectedThemeNames == reference.selectedThemeNames, "new selection not authoritative")
                        require(current.iconOverrides == reference.iconOverrides, "new overrides not authoritative or strict")
                        require(d.writes.isEmpty && same(domain(d, suite), data), "new/corrupt read mutated defaults")
                    }
                }
            }
        }
    }
    static func lifecycleCases() {
        let data = seed()
        withSuite(data) { d, suite in
            let current = EagleIconThemePreferences(defaults: d)
            current.selectedThemeNames = []
            require(d.writes == [selected] && d.object(forKey: overrides) == nil, "selection setter migrated another field")
            require(current.selectedThemeNames.isEmpty && current.iconOverrides == choices, "setter-before-get changed old overrides or revived selection")
            current.iconOverrides = [:]
            let restarted = EagleIconThemePreferences(defaults: UserDefaults(suiteName: suite)!)
            require(restarted.selectedThemeNames.isEmpty && restarted.iconOverrides.isEmpty, "clear resurrected legacy values")
            require(d.stringArray(forKey: selected) == [] && d.dictionary(forKey: overrides)?.isEmpty == true, "clear deleted empty sentinel")
            neighbors(d, suite, data)
        }
        withSuite(data) { d, suite in
            let current = EagleIconThemePreferences(defaults: d)
            current.iconOverrides = ["only": "New"]
            require(d.writes == [overrides] && d.object(forKey: selected) == nil, "override setter migrated selection")
            require(current.iconOverrides == ["only": "New"] && current.selectedThemeNames == names, "override setter-before-get changed selection")
            neighbors(d, suite, data)
        }
        withSuite(data) { d, suite in
            let current = EagleIconThemePreferences(defaults: d)
            _ = current.selectedThemeNames; _ = current.iconOverrides
            d.set(["Updated", "Updated", "東京"], forKey: selected)
            d.set(["updated.app": "New"], forKey: overrides); d.reset()
            require(current.selectedThemeNames == ["Updated", "Updated", "東京"] && current.iconOverrides == ["updated.app": "New"], "new preference reads became stale")
            require(d.writes.isEmpty, "new reads rewrote values")
            d.set(["wrong", 1] as [Any], forKey: selected)
            d.set(["valid": "New", "bad": 1] as [String: Any], forKey: overrides); d.reset()
            require(current.selectedThemeNames.isEmpty && current.iconOverrides.isEmpty && d.writes.isEmpty, "corruption fell back/partially decoded/repaired")
            neighbors(d, suite, data)
        }
        for key in [selected, overrides] {
            withSuite(data) { d, suite in
                let current = EagleIconThemePreferences(defaults: d); d.droppedWrites = 1
                if key == selected {
                    require(current.selectedThemeNames == names && d.object(forKey: selected) == nil, "dropped selection write hid data")
                    require(current.selectedThemeNames == names && d.object(forKey: overrides) == nil, "selection retry changed another field")
                } else {
                    require(current.iconOverrides == choices && d.object(forKey: overrides) == nil, "dropped override write hid data")
                    require(current.iconOverrides == choices && d.object(forKey: selected) == nil, "override retry changed another field")
                }
                require(d.writes == [key, key], "retry did not use only its field")
                neighbors(d, suite, data)
            }
        }
        withSuite(data) { first, suite in
            withSuite([selected: ["Other"], overrides: ["other.app": "Other"]]) { second, otherSuite in
                let before = domain(second, otherSuite)
                let current = EagleIconThemePreferences(defaults: first)
                current.selectedThemeNames = []; current.iconOverrides = [:]
                let other = EagleIconThemePreferences(defaults: second)
                require(other.selectedThemeNames == ["Other"] && other.iconOverrides == ["other.app": "Other"], "suites shared selections")
                require(same(domain(second, otherSuite), before), "one suite wrote another suite")
                neighbors(first, suite, data)
            }
        }
    }
    static func shapeCases() {
        for value in [nil, "", "material", "future-rounded", ["wrong"], 17, Data([0])] as [Any?] {
            var data = seed(); data[shape] = value
            withSuite(data) { d, suite in
                let current = EagleIconThemePreferences(defaults: d)
                let expected = ReferenceIconThemePreferences(defaults: d).shapeRawValue; d.reset()
                require(current.shapeRawValue == expected && d.writes.isEmpty && same(domain(d, suite), data), "shape read changed behavior or migrated preferences")
                current.shapeRawValue = "material"
                require(d.writes == [shape] && d.object(forKey: selected) == nil && d.object(forKey: overrides) == nil, "shape setter changed another field")
                var after = data; after[shape] = "material"
                require(same(domain(d, suite), after), "shape setter changed neighbors")
            }
        }
    }
    static func process(_ stage: String, suite: String) {
        require(suite.hasPrefix(prefix), "refusing nonfixture suite")
        let d = UserDefaults(suiteName: suite)!
        if stage == "cleanup" { d.removePersistentDomain(forName: suite); _ = d.synchronize(); return }
        let current = EagleIconThemePreferences(defaults: d)
        if stage == "migrate" {
            d.setPersistentDomain(seed(), forName: suite)
            require(current.selectedThemeNames == names && current.iconOverrides == choices, "process migration changed values")
        } else if stage == "reload-and-clear" {
            require(d.object(forKey: selected) != nil && d.object(forKey: overrides) != nil, "new process lacks current prefs")
            require(current.selectedThemeNames == names && current.iconOverrides == choices, "process readback changed values")
            d.set(["changed legacy"], forKey: oldSelected); d.set(["changed": "legacy"], forKey: oldOverrides)
            require(current.selectedThemeNames == names && current.iconOverrides == choices, "later legacy change won over new values")
            current.selectedThemeNames = []; current.iconOverrides = [:]
        } else if stage == "reload-empty" {
            require(d.stringArray(forKey: selected) == [] && d.dictionary(forKey: overrides)?.isEmpty == true, "empty values not persisted")
            require(current.selectedThemeNames.isEmpty && current.iconOverrides.isEmpty, "process restart resurrected old values")
            require(d.stringArray(forKey: oldSelected) == ["changed legacy"] && d.dictionary(forKey: oldOverrides) as? [String: String] == ["changed": "legacy"], "migration/clear erased old data")
        } else { preconditionFailure("Unknown stage") }
        require(d.string(forKey: shape) == "future-rounded" && d.bool(forKey: pending), "process changed shape/recovery marker")
        require(d.stringArray(forKey: neighbor) == ["keep", "東京"], "process changed unrelated preference")
        require(d.synchronize(), "fixture synchronize failed")
        print("PASS: process stage \(stage)")
    }
}

@main enum IconPreferenceMain {
    @MainActor static func main() {
        if CommandLine.arguments.count == 3 { IconChecks.process(CommandLine.arguments[1], suite: CommandLine.arguments[2]); return }
        IconChecks.differentialCases(); IconChecks.authorityCases(); IconChecks.lifecycleCases(); IconChecks.shapeCases()
        print("PASS: \(IconChecks.cases) isolated icon preference suites; frozen getter parity, independent migration, canonical priority, corruption, clear, live reads, shape, retry and isolation")
    }
}
