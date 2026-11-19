import Foundation
import SwiftUI

nonisolated final class LanguageDefaults: UserDefaults, @unchecked Sendable {
    var writes: [String] = []
    var droppedWrites = 0
    override func set(_ value: Any?, forKey key: String) {
        writes.append(key)
        if droppedWrites > 0 { droppedWrites -= 1; return }
        super.set(value, forKey: key)
    }
}

@MainActor enum LanguageChecks {
    static let current = "eagle.interfaceLanguage"
    static let legacy = "lara.interfaceLanguage"
    static let neighbor = "eagle.fixture.neighbor"
    static let prefix = "eagle.language-migration.fixture."
    static var cases = 0
    static func require(_ value: @autoclosure () -> Bool, _ message: String) {
        precondition(value(), "FAIL: " + message)
    }
    static func equal(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        NSDictionary(dictionary: a).isEqual(NSDictionary(dictionary: b))
    }
    static func domain(_ d: UserDefaults, _ suite: String) -> [String: Any] {
        d.persistentDomain(forName: suite) ?? [:]
    }
    static func withSuite(_ seed: [String: Any], _ body: (LanguageDefaults, String) -> Void) {
        let suite = prefix + UUID().uuidString
        let d = LanguageDefaults(suiteName: suite)!
        d.setPersistentDomain(seed, forName: suite)
        d.writes.removeAll()
        defer { d.removePersistentDomain(forName: suite) }
        body(d, suite); cases += 1
    }
    static func preserve(_ d: UserDefaults, _ suite: String, _ seed: [String: Any]) {
        require(equal(domain(d, suite).filter { $0.key != current }, seed.filter { $0.key != current }),
                "migration changed legacy or neighboring data")
    }

    static func legacyCases() {
        let values: [Any?] = [nil, "en", "es", "zh-Hans", "ru", "vi", "", "ES", "es-MX", "fr", 42, ["es"], Data([1, 2])]
        for value in values {
            var seed: [String: Any] = [neighbor: ["keep", "東京"]]; seed[legacy] = value
            withSuite(seed) { d, suite in
                let expected = referenceLanguage(defaults: d).rawValue
                let migratedRaw = d.string(forKey: legacy) ?? "en"
                require(EagleLanguage.resolve(defaults: d).rawValue == expected, "pre-bootstrap language changed")
                require(d.writes.isEmpty && equal(domain(d, suite), seed), "resolver mutated defaults")
                let first = AppLanguageBootstrap(defaults: d)
                require(first.firstRead.rawValue == expected, "first AppStorage read used the wrong language")
                require(d.string(forKey: current) == migratedRaw, "migration changed the inherited getter result")
                require(d.writes == [current], "migration did not use one current-key write")
                preserve(d, suite, seed)
                d.writes.removeAll()
                EagleLanguage.migratePreference(defaults: d)
                require(d.writes.isEmpty, "migration was not idempotent")
                require(AppLanguageBootstrap(defaults: UserDefaults(suiteName: suite)!).firstRead.rawValue == expected,
                        "recreated AppStorage lost the migrated language")
            }
        }
    }

    static func currentCases() {
        let values: [(Any, EagleLanguage)] = [
            ("en", .english), ("es", .spanish), ("zh-Hans", .chinese), ("ru", .russian), ("vi", .vietnamese),
            ("", .english), ("ES", .english), ("future-language", .english),
            (17, .english), (["es"], .english), (Data([3, 4]), .english),
        ]
        for (value, expected) in values {
            let seed: [String: Any] = [legacy: "es", current: value, neighbor: "keep"]
            withSuite(seed) { d, suite in
                require(EagleLanguage.resolve(defaults: d) == expected, "current language failed priority/fallback")
                let bootstrap = AppLanguageBootstrap(defaults: d)
                require(bootstrap.firstRead == expected, "AppStorage disagreed with current-key resolution")
                require(d.writes.isEmpty && equal(domain(d, suite), seed), "current or malformed language was rewritten")
            }
        }
    }

    static func lifecycleCases() {
        withSuite([legacy: "es", neighbor: "keep"]) { d, suite in
            d.droppedWrites = 1
            let first = AppLanguageBootstrap(defaults: d)
            require(first.firstRead == .spanish, "discarded migration write caused an English first read")
            require(d.object(forKey: current) == nil, "fixture did not discard the write")
            require(EagleLanguage.resolve(defaults: d) == .spanish, "failed persistence hid the old language")
            EagleLanguage.migratePreference(defaults: d)
            require(d.writes == [current, current] && d.string(forKey: current) == "es", "migration retry failed")
            preserve(d, suite, [legacy: "es", neighbor: "keep"])
        }
        withSuite([legacy: "ru", neighbor: "keep"]) { d, suite in
            d.set("vi", forKey: current); d.writes.removeAll()
            let bootstrap = AppLanguageBootstrap(defaults: d)
            require(bootstrap.firstRead == .vietnamese && d.writes.isEmpty, "pre-bootstrap choice was replaced")
            bootstrap.select(.chinese)
            require(d.string(forKey: current) == "zh-Hans", "AppStorage saved to the wrong key")
            require(EagleLanguage.resolve(defaults: d) == .chinese, "resolver cached the old language")
            require(d.string(forKey: legacy) == "ru", "AppStorage rewrote legacy language")
            preserve(d, suite, [legacy: "ru", neighbor: "keep"])
            for language in EagleLanguage.allCases {
                d.set(language.rawValue, forKey: current)
                require(EagleLanguage.resolve(defaults: d) == language, "current language read became stale")
                require(AppLanguageBootstrap(defaults: d).firstRead == language, "later view bootstrap changed language")
            }
        }
        withSuite([legacy: "es"]) { first, _ in
            withSuite([legacy: "ru"]) { second, secondSuite in
                let before = domain(second, secondSuite)
                let a = AppLanguageBootstrap(defaults: first)
                a.select(.vietnamese)
                require(EagleLanguage.resolve(defaults: second) == .russian, "suites shared languages")
                require(equal(domain(second, secondSuite), before), "one suite changed another")
                require(AppLanguageBootstrap(defaults: second).firstRead == .russian, "second bootstrap inherited the first")
            }
        }
    }

    static func process(_ stage: String, suite: String) {
        require(suite.hasPrefix(prefix), "refusing a nonfixture preference suite")
        let d = UserDefaults(suiteName: suite)!
        if stage == "cleanup" { d.removePersistentDomain(forName: suite); _ = d.synchronize(); return }
        if stage == "migrate" {
            d.setPersistentDomain([legacy: "es", neighbor: "keep"], forName: suite)
            require(AppLanguageBootstrap(defaults: d).firstRead == .spanish, "process first read changed legacy language")
        } else if stage == "change" {
            require(d.string(forKey: current) == "es", "process lost the migrated preference")
            let bootstrap = AppLanguageBootstrap(defaults: d)
            require(bootstrap.firstRead == .spanish, "new process used wrong initial language")
            bootstrap.select(.vietnamese)
        } else if stage == "reload" {
            require(d.string(forKey: current) == "vi", "changed language was not persisted")
            d.set("zh-Hans", forKey: legacy)
            require(AppLanguageBootstrap(defaults: d).firstRead == .vietnamese, "legacy update overrode a current selection")
        } else { preconditionFailure("Unknown process stage") }
        require(d.string(forKey: legacy) == (stage == "reload" ? "zh-Hans" : "es"), "migration/change erased old preference")
        require(d.string(forKey: neighbor) == "keep", "process changed neighboring preference")
        require(d.synchronize(), "fixture preference synchronization failed")
        print("PASS: language process stage \(stage)")
    }
}

@main enum LanguageMigrationMain {
    @MainActor static func main() {
        if CommandLine.arguments.count == 3 { LanguageChecks.process(CommandLine.arguments[1], suite: CommandLine.arguments[2]); return }
        LanguageChecks.legacyCases(); LanguageChecks.currentCases(); LanguageChecks.lifecycleCases()
        print("PASS: \(LanguageChecks.cases) isolated language suites; frozen resolver parity, real AppStorage first reads, current priority, invalid values, retry, live changes and isolation")
    }
}
