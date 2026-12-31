#!/usr/bin/env python3
"""Exercise recognized suppression mirrors as one reversible file transaction."""
from pathlib import Path
import argparse
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--baseline', type=Path)
args = parser.parse_args()
path = root / 'EagleSources/EagleServices/Preferences/EagleMobileGestaltAccess.swift'
service = (args.baseline or path).read_text().split('/// Temporary composition bridge:')[0]
if not args.baseline:
    before = (root / 'build/hide-domain-review-149/source-before/EagleSources/EagleServices/Preferences/EagleMobileGestaltAccess.swift').read_text()
    for marker in ['    func writeCache(', '    func readCompleteCache(', '    func writeVerifiedCache(', '    func setPreference(']:
        assert declaration(service, marker) == declaration(before, marker), marker
view = (root / 'EagleSources/views/new/HideDockIslandView.swift').read_text()
read_ui = declaration(view, '    private func readSystemIslandSetting()').replace('private func', 'func', 1)
swift = r'''
import Foundation
import CoreFoundation

@MainActor final class Provider {
    var documents: [String: Data] = [:]
    var unreadable: Set<String> = []
    var reads: [String] = []
    var writes: [(String, Data)] = []
    var faults: [Int: String] = [:]
    var failNextRead = false
    var readHook: ((String) -> Void)?
    var writeHook: ((String, Int) -> Void)?
}
@MainActor final class State {
    let providers = [Provider(), Provider()]
    var selected = 0, active = 0, begins = 0, ends = 0, factories = 0
    var generation = 1
    var switchProviderAfterWrite = false
}
func normalized(_ p: String) -> String { p.hasPrefix("/var/") ? "/private" + p : p }
@MainActor func access(_ state: State) -> EagleMobileGestaltAccess {
    EagleMobileGestaltAccess(overwrite: { _, _, _ in fatalError("Not a generic preference") },
        read: { _, _ in fatalError("Island uses a captured session") }, respring: { fatalError("No automatic reload") },
        islandSession: {
        state.factories += 1
        let provider = state.providers[state.selected], generation = state.generation
        return .init(document: { path, limit in
            precondition(state.active == 1)
            let path = normalized(path)
            provider.reads.append(path); provider.readHook?(path)
            if provider.failNextRead { provider.failNextRead = false; return .unreadable }
            if provider.unreadable.contains(path) { return .unreadable }
            guard let data = provider.documents[path] else { return .missing }
            precondition(data.count <= limit)
            return .present(data)
        }, overwrite: { path, data in
            precondition(state.active == 1)
            let path = normalized(path)
            provider.writes.append((path, data))
            let fault = provider.faults[provider.writes.count] ?? ""
            if state.switchProviderAfterWrite { state.selected = 1 }
            if fault != "drop-true" && fault != "drop-false" {
                provider.documents[path] = fault.hasPrefix("partial") ? Data("torn".utf8) : data
            }
            if fault == "readback-fails" { provider.failNextRead = true }
            provider.writeHook?(path, provider.writes.count)
            return (!fault.hasSuffix("false"), "fixture")
        }, begin: {
            precondition(state.active == 0)
            guard generation == state.generation else { return false }
            state.active = 1; state.begins += 1; return true
        }, end: {
            precondition(state.active == 1); state.active = 0; state.ends += 1
        })
    })
}
@MainActor final class EagleAccessManager {
    private static var installed: EagleAccessManager?
    static var shared: EagleAccessManager { get { installed! } set { installed = newValue } }
    let state: State
    var sbxready = true
    init(_ state: State) { self.state = state }
}
extension EagleMobileGestaltAccess {
    static func legacy(manager: EagleAccessManager) -> Self { access(manager.state) }
}
@MainActor final class UserDefaults {
    static let standard = UserDefaults()
    var values: [String: Bool] = [:]
    func set(_ v: Bool, forKey key: String) { values[key] = v }
    func bool(forKey key: String) -> Bool { values[key] ?? false }
}
struct fileloc { let rawValue: String; static var springboard = fileloc(rawValue: "") }
struct HideSurfacesNotice { let message: String }
@MainActor final class HideFixture {
    let mgr: EagleAccessManager
    var springBoardPreferencesPath: String { fileloc.springboard.rawValue }
    var systemIslandSuppressed = false, islandReadFailed = false, isReadingSystemIslandSetting = false
    var notice: HideSurfacesNotice?
    init(_ manager: EagleAccessManager) { mgr = manager }
    UI_READ
}
@main struct Checks {
    @MainActor static func main() throws {
        let paths = [
            "/var/Managed Preferences/mobile/com.apple.springboard.plist",
            "/private/var/mobile/Library/Preferences/com.apple.springboard.plist",
            "/var/Managed Preferences/mobile/.GlobalPreferences.plist",
            "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist"
        ].map(normalized)
        let primary = paths[0], global = paths[3], key = "SBSuppressDynamicIslandCompletely"
        func bytes(_ value: Any? = nil) throws -> Data {
            var dictionary: [String: Any] = ["keep": ["nested": 7], "data": Data([1, 2, 3])]
            if let value { dictionary[key] = value }
            return try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
        }
        func fresh(_ managed: Bool = false, _ mirrored: Bool = true) throws -> (State, Provider, EagleMobileGestaltAccess) {
            let state = State()
            state.providers[0].documents = [primary: try bytes(managed), global: try bytes(mirrored)]
            let selected = state.providers[0]
            return (state, selected, access(state))
        }
        func value(_ p: Provider, _ path: String) throws -> Any? {
            guard let data = p.documents[path] else { return nil }
            return (try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as! [String: Any])[key]
        }
        func balanced(_ state: State) { precondition(state.active == 0 && state.begins == state.ends && state.factories == state.begins) }
        do {
            let (state, provider, a) = try fresh()
            let manager = EagleAccessManager(state); EagleAccessManager.shared = manager
            fileloc.springboard = fileloc(rawValue: primary)
            let ui = HideFixture(manager)
            ui.readSystemIslandSetting(); EagleHiddenIsland.remember()
            let before = provider.documents
            if BASELINE {
                precondition(!ui.systemIslandSuppressed && !UserDefaults.standard.bool(forKey: EagleHiddenIsland.key))
                precondition(a.setVerifiedIslandSuppression(path: primary, enabled: false).ok)
                let stillOn = try value(provider, global) as? Bool
                precondition(stillOn == true && provider.documents[global] == before[global])
                print("BASELINE REPRODUCED: global=true/managed=false -> actual UI/cache OFF; explicit OFF verifies managed while global remains true")
                return
            }
            precondition(ui.systemIslandSuppressed && UserDefaults.standard.bool(forKey: EagleHiddenIsland.key))
            precondition(a.setVerifiedIslandSuppression(path: primary, enabled: false).ok)
            ui.readSystemIslandSetting(); EagleHiddenIsland.remember()
            precondition(!ui.systemIslandSuppressed && !UserDefaults.standard.bool(forKey: EagleHiddenIsland.key))
            for path in [primary, global] {
                let dictionary = try PropertyListSerialization.propertyList(from: provider.documents[path]!, options: [], format: nil) as! [String: Any]
                precondition(dictionary[key] == nil && dictionary["keep"] as? [String: Int] == ["nested": 7] && dictionary["data"] as? Data == Data([1, 2, 3]))
            }
            precondition(provider.writes.count == 2); balanced(state)
            print("PASS: production aggregate UI/cache detects global true; OFF removes only the key in both existing documents")
        }
        for faults in [[1: "partial-false"], [2: "partial-false"], [1: "write-false"], [2: "readback-fails"], [2: "partial-false", 3: "write-false"], [2: "partial-false", 3: "drop-false"]] {
            let (state, provider, a) = try fresh(); let before = provider.documents
            provider.faults = faults
            let result = a.setVerifiedIslandSuppression(path: primary, enabled: false)
            precondition(!result.ok)
            if faults[3] == "drop-false" {
                precondition(provider.documents[primary] == before[primary] && provider.documents[global] != before[global])
                precondition(provider.writes.count == 4 && result.message.contains("could not be verified"))
            } else {
                precondition(provider.documents == before && result.message.contains("restored"))
            }
            precondition(state.begins == 1); balanced(state)
            print("PASS: multi-document fault \(faults.sorted { $0.key < $1.key }) rolls back every attempted file; rollback false is read back")
        }
        for invalid in ["unreadable", "malformed", "nonboolean"] {
            let (state, provider, a) = try fresh()
            if invalid == "unreadable" { provider.unreadable.insert(global) }
            if invalid == "malformed" { provider.documents[global] = Data("bad".utf8) }
            if invalid == "nonboolean" { provider.documents[global] = try bytes(1) }
            let before = provider.documents
            precondition(!a.readIslandSuppression(path: primary).ok)
            precondition(!a.setVerifiedIslandSuppression(path: primary, enabled: false).ok)
            precondition(!a.setVerifiedIslandSuppression(path: primary, enabled: true).ok)
            precondition(provider.writes.isEmpty && provider.documents == before); balanced(state)
            print("PASS: alternate \(invalid) aborts before any write and cannot report OFF")
        }
        do {
            let (state, provider, a) = try fresh()
            let original = provider.documents[primary]
            provider.faults = [2: "partial-false"]
            provider.writeHook = { _, ordinal in
                if ordinal == 4 { provider.documents[global] = Data("changed-after-its-rollback".utf8) }
            }
            let result = a.setVerifiedIslandSuppression(path: primary, enabled: false)
            precondition(!result.ok && result.message.contains("could not be verified"))
            precondition(provider.documents[primary] == original && provider.documents[global] == Data("changed-after-its-rollback".utf8))
            balanced(state)
            print("PASS: final rollback sweep catches a later rollback invalidating an earlier document verification")
        }
        for mixed in [false, true] {
            let state = State(), provider = state.providers[0], a = access(state)
            let alreadyTrue = try PropertyListSerialization.data(fromPropertyList: [key: true, "other": ["nested": 7]], format: .xml, options: 0)
            let mirror = try PropertyListSerialization.data(fromPropertyList: [key: !mixed, "other": "preserve"], format: .xml, options: 0)
            provider.documents = [primary: alreadyTrue, global: mirror]
            precondition(a.setVerifiedIslandSuppression(path: primary, enabled: true).ok)
            precondition(provider.documents[primary] == alreadyTrue)
            if mixed {
                precondition(provider.writes.map(\.0) == [global])
                let on = try value(provider, global) as? Bool
                precondition(on == true)
            } else { precondition(provider.writes.isEmpty && provider.documents[global] == mirror) }
            balanced(state)
            print("PASS: XML already-true ON remains byte-identical, mixed=\(mixed); only an existing false duplicate is written")
        }
        do {
            let state = State()
            let a = access(state), selected = state.providers[0]
            precondition(a.setVerifiedIslandSuppression(path: primary, enabled: false).ok && selected.writes.isEmpty)
            precondition(a.readIslandSuppression(path: primary).value == false)
            precondition(a.setVerifiedIslandSuppression(path: primary, enabled: true).ok)
            precondition(Set(selected.documents.keys) == [primary] && selected.writes.count == 1)
            balanced(state)
            print("PASS: all missing OFF does not create; ON creates only confirmed-missing canonical primary")
        }
        do {
            let state = State(), a = access(state), provider = state.providers[0]
            provider.faults = [1: "partial-false"]
            let result = a.setVerifiedIslandSuppression(path: primary, enabled: true)
            precondition(!result.ok && result.message.contains("could not be verified"))
            precondition(provider.writes.count == 1 && provider.documents[primary] == Data("torn".utf8)); balanced(state)
            print("PASS: failed new canonical domain remains explicitly unverified; no synthetic empty plist or deletion")
        }
        do {
            let state = State(), a = access(state), provider = state.providers[0]
            let original = try bytes(false)
            provider.documents[global] = original
            provider.faults = [2: "partial-false"]
            let result = a.setVerifiedIslandSuppression(path: primary, enabled: true)
            precondition(!result.ok && result.message.contains("could not be verified"))
            precondition(provider.documents[global] == original && provider.documents[primary] == Data("torn".utf8))
            precondition(provider.writes.map(\.0) == [global, primary, global]); balanced(state)
            print("PASS: failed canonical creation restores every existing duplicate first changed; absence recovery stays unknown")
        }
        do {
            let state = State(), a = access(state), provider = state.providers[0]
            for (index, path) in paths.enumerated() { provider.documents[path] = try bytes(index % 2 == 0) }
            precondition(a.setVerifiedIslandSuppression(path: primary, enabled: false).ok)
            for path in paths {
                let dictionary = try PropertyListSerialization.propertyList(from: provider.documents[path]!, options: [], format: nil) as! [String: Any]
                precondition(dictionary[key] == nil && dictionary["keep"] as? [String: Int] == ["nested": 7])
            }
            precondition(provider.writes.count == 4 && state.begins == 1); balanced(state)
            print("PASS: all four existing named domains restore only the exact Boolean key under one lease")
        }
        do {
            let (state, provider, a) = try fresh(false, false)
            provider.documents[paths[1]] = try bytes()
            let untouched = provider.documents[paths[1]]
            state.switchProviderAfterWrite = true
            precondition(a.setVerifiedIslandSuppression(path: "/var/Managed Preferences/mobile/com.apple.springboard.plist", enabled: true).ok)
            let own = try value(provider, primary) as? Bool, mirrored = try value(provider, global) as? Bool
            precondition(own == true && mirrored == true && provider.documents[paths[1]] == untouched)
            precondition(provider.documents[paths[2]] == nil && state.providers[1].documents.isEmpty && state.providers[1].writes.isEmpty)
            precondition(state.begins == 1 && Set(provider.reads) == Set(paths)); balanced(state)
            print("PASS: ON synchronizes existing keys only; aliases deduplicate four paths, provider selection cannot retarget transaction")
        }
        do {
            let (state, provider, a) = try fresh()
            precondition(a.setVerifiedIslandSuppression(path: "/var/mobile/Library/Preferences/.GlobalPreferences.plist", enabled: false).ok)
            let own = try value(provider, primary), mirrored = try value(provider, global)
            precondition(own == nil && mirrored == nil && provider.writes.count == 2 && Set(provider.reads) == Set(paths)); balanced(state)
            print("PASS: alternate /var alias recognizes the same four domains without duplicate writes")
        }
        for phase in ["before-first", "before-second"] {
            let (state, provider, a) = try fresh()
            let before = provider.documents
            let external = try bytes(false)
            var changed = false
            provider.readHook = { path in
                let ready = phase == "before-first" ? provider.reads.count == 5 : provider.writes.count == 1 && path == global
                if ready && !changed { changed = true; provider.documents[global] = external }
            }
            let result = a.setVerifiedIslandSuppression(path: primary, enabled: false)
            precondition(!result.ok && changed && provider.documents[global] == external)
            precondition(provider.documents[primary] == before[primary])
            precondition(phase == "before-first" ? provider.writes.isEmpty : provider.writes.count == 2); balanced(state)
            print("PASS: current bytes rechecked \(phase); external document preserved and earlier writes recovered")
        }
        do {
            let (state, provider, a) = try fresh()
            let arbitrary = "/fixture/one.plist"
            provider.documents[arbitrary] = try bytes(true)
            let globalBefore = provider.documents[global]
            precondition(a.setVerifiedIslandSuppression(path: arbitrary, enabled: false).ok)
            precondition(provider.documents[global] == globalBefore && provider.writes.count == 1 && Set(provider.reads) == [arbitrary]); balanced(state)
            print("PASS: arbitrary existing test path retains single-document behavior")
        }
    }
}
'''.replace('UI_READ', read_ui).replace('if BASELINE {', 'if true {' if args.baseline else 'if false {')
with tempfile.TemporaryDirectory(prefix='eagle-island-domains-') as directory:
    folder = Path(directory)
    (folder / 'Service.swift').write_text(service)
    (folder / 'Checks.swift').write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / 'EagleSources/EagleServices/Files/EagleVerifiedFileTransaction.swift'),
        str(root / 'EagleSources/EagleServices/Preferences/EaglePropertyListService.swift'),
        str(root / 'EagleSources/views/new/EagleHiddenIsland.swift'),
        str(folder / 'Service.swift'), str(folder / 'Checks.swift'), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
