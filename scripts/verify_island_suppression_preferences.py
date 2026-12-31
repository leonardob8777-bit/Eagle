#!/usr/bin/env python3
"""Exercise Island preference recovery with invisible local files and fixed providers."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
src = root / 'EagleSources'
view = (root / app_source_path('views/new/HideDockIslandView.swift')).read_text()
methods = '\n'.join(declaration(view, marker).replace('private func', 'func', 1) for marker in (
    '    private func readSystemIslandSetting()',
    '    private func updateSystemIslandSuppression(',
    '    private func logIslandSuppression(',
    '    private func plistBoolean(',
))
assert 'fileExists' not in methods
service = (root / app_source_path('EagleServices/Preferences/EagleMobileGestaltAccess.swift')).read_text()
assert 'manager.overwriteFile(target: path, data: data, fallback_vfs: false)' in service
assert 'snapshot.engine.readFile(' in service and 'snapshot.engine.listDirectory(' in service
assert 'snapshot.readFile(' not in service and 'snapshot.listDirectory(' not in service

swift = r'''
import Foundation
import CoreFoundation

nonisolated final class State: @unchecked Sendable {
    var generation: UInt64 = 1
    var selected = 1, active = 0, begins = 0, ends = 0, denied = 0
    var bytes: [Int: Data] = [:]
    var unreadable = false, failListing = false, listedName = true
    var rejectBegin = false, swapSelectionOnRead = false, advanceGenerationOnCapture = false
    var wrongSize = false, sizeChanges = false, sizeCalls = 0
    var writes = [Int: Int](), reads = [Int: Int](), listings = [Int: Int]()
    var corruptAt: Set<Int> = [], dropAt: Set<Int> = [], rejectAt: Set<Int> = []
    var operations: [String] = []
    var target = ""
    func check(_ label: String, engine: Int) {
        precondition(active == 1, "Engine IO must be inside exactly one reservation")
        operations.append("\(label):\(engine)")
    }
}

nonisolated final class Engine: EagleVFSReadAccess, EagleVFSWriteAccess, @unchecked Sendable {
    let state: State
    let number: Int
    init(_ state: State, _ number: Int) { self.state = state; self.number = number }
    func fileSize(path: String) -> Int64 {
        state.check("size", engine: number); state.sizeCalls += 1
        guard let data = state.bytes[number] else { return -1 }
        return Int64(data.count + (state.wrongSize || state.sizeChanges && state.sizeCalls % 2 == 0 ? 1 : 0))
    }
    func readFile(path: String, maxSize: Int) -> Data? {
        state.check("read", engine: number); state.reads[number, default: 0] += 1
        if state.swapSelectionOnRead { state.selected = 2; state.swapSelectionOnRead = false }
        guard !state.unreadable, let data = state.bytes[number], data.count <= maxSize else { return nil }
        return data
    }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { fatalError("No chunk reads") }
    func listDirectory(path: String) -> EagleVFSListResult {
        state.check("list", engine: number); state.listings[number, default: 0] += 1
        if state.failListing { return .failed(-13) }
        let names = state.listedName ? [EagleVFSDirectoryEntry(name: URL(fileURLWithPath: state.target).lastPathComponent, isDirectory: false)] : []
        return .listed(names)
    }
    func overwriteFile(target: String, source: String) -> Int32 {
        state.check("write", engine: number)
        precondition(target == state.target)
        state.writes[number, default: 0] += 1
        let ordinal = state.writes[number]!
        if state.rejectAt.contains(ordinal) { return -7 }
        if !state.dropAt.contains(ordinal) {
            state.bytes[number] = state.corruptAt.contains(ordinal) ? Data("torn".utf8) : try! Data(contentsOf: URL(fileURLWithPath: source))
        }
        return 0
    }
    func writeFile(path: String, data: Data) -> Bool { fatalError("No unverified create") }
    func zeroFile(path: String, entireFile: Bool) -> Int32 { fatalError("No zeroing") }
}

@MainActor final class EagleAccessManager {
    private static var installed: EagleAccessManager?
    static var shared: EagleAccessManager {
        get { installed! }
        set { installed = newValue }
    }
    let state: State
    var sbxready = true, vfsready = true
    var preparedEngineIdentifier: String? = "lara"
    var localWrites = 0, restarts = 0, snapshots = 0
    var unsafeWrite = false
    init(_ state: State) { self.state = state }
    func fileBrowserReadSnapshot() -> EagleFileBrowserReadSnapshot {
        snapshots += 1
        let selected = state.selected, generation = state.generation, state = state
        if state.advanceGenerationOnCapture { state.generation += 1 }
        return .init(engine: Engine(state, selected), isVFSReady: vfsready,
                     nativeReservation: .init(generation: generation, begin: { expected in
            precondition(state.active == 0, "No nested reservations")
            guard !state.rejectBegin, expected == state.generation else { state.denied += 1; return false }
            state.begins += 1; state.active = 1; return true
        }, end: {
            precondition(state.active == 1); state.ends += 1; state.active = 0
        }))
    }
    func overwriteFile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        precondition(!fallback_vfs, "Only fixed engine may perform Island fallback")
        localWrites += 1
        return (false, unsafeWrite ? "unsafe target: fixture" : "local access denied")
    }
    func respring() { restarts += 1 }
}
nonisolated enum EagleSandboxFileWriter {
    static func isUnsafeTargetFailure(_ result: (ok: Bool, message: String)) -> Bool {
        !result.ok && result.message.hasPrefix("unsafe target:")
    }
    static func knownUnsafeTarget(path: String) -> Bool { false }
}
@MainActor final class UserDefaults {
    static let standard = UserDefaults()
    var values: [String: Bool] = [:]
    func set(_ value: Bool, forKey key: String) { values[key] = value }
    func bool(forKey key: String) -> Bool { values[key] ?? false }
}
struct fileloc { let rawValue: String; static var springboard = fileloc(rawValue: "") }
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
enum AppState { case active, inactive }
final class UIApplication { static let shared = UIApplication(); var applicationState = AppState.active }
struct HideSurfacesNotice { let message: String; var offersRespring = false }
final class Logger { var lines: [String] = []; func log(_ s: String) { lines.append(s) }; func flushToDisk() {} }
let globallogger = Logger()
enum EagleSystemIslandSuppressionNotice {
    static func text(enabled: Bool, version: OperatingSystemVersion) -> (en: String, es: String) { ("Saved; reload to check", "Guardado") }
}
@MainActor final class HideFixture {
    let mgr: EagleAccessManager
    var springBoardPreferencesPath: String { mgr.state.target }
    let suppressSystemIslandKey = "SBSuppressDynamicIslandCompletely"
    var systemIslandSuppressed = true, isReadingSystemIslandSetting = false
    var isUpdatingIslandSetting = false, islandReadFailed = false, islandSupported = true
    var islandInspectionStatus: String?
    var dockInspectionStatus: String?
    var busy = false
    var notice: HideSurfacesNotice?
    init(_ manager: EagleAccessManager) { mgr = manager }
    METHODS
}

@main struct Checks {
    @MainActor static func main() throws {
        let key = "SBSuppressDynamicIslandCompletely"
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let virtual = root.appendingPathComponent("not-locally-readable/preferences.plist").path
        precondition(!FileManager.default.fileExists(atPath: virtual))
        func bytes(_ value: Any? = true) throws -> Data {
            var dict: [String: Any] = ["other": ["nested": 7], "binary": Data([1, 2, 3])]
            if let value { dict[key] = value }
            return try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        }
        func fresh(_ data: Data? = nil) -> (State, EagleAccessManager, EagleMobileGestaltAccess) {
            let state = State(); state.target = virtual; state.bytes[1] = data
            let manager = EagleAccessManager(state)
            EagleAccessManager.shared = manager; fileloc.springboard = fileloc(rawValue: virtual)
            return (state, manager, .legacy(manager: manager))
        }
        func balanced(_ state: State) { precondition(state.active == 0 && state.begins == state.ends) }
        func dictionary(_ state: State) throws -> [String: Any] {
            try PropertyListSerialization.propertyList(from: state.bytes[1]!, options: [], format: nil) as! [String: Any]
        }
        let original = try bytes()
        do {
            let (state, manager, access) = fresh(original)
            precondition(state.operations.isEmpty && manager.snapshots == 0)
            let read = access.readIslandSuppression(path: virtual)
            precondition(read.ok && read.value == true && state.begins == 1)
            precondition(access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok)
            let off = try dictionary(state)
            precondition(off[key] == nil && off["other"] as? [String: Int] == ["nested": 7] && off["binary"] as? Data == Data([1, 2, 3]))
            precondition(state.writes[1] == 1 && state.begins == 2 && state.operations.allSatisfy { $0.hasSuffix(":1") })
            precondition(access.setVerifiedIslandSuppression(path: virtual, enabled: true).ok)
            let on = try dictionary(state)
            precondition(on[key] as? Bool == true)
            precondition(manager.restarts == 0); balanced(state)
            print("PASS: invisible local path reads provider; OFF/ON preserve all unrelated keys, exact readback, one lease per action, no reload")
        }
        do {
            let (state, _, access) = fresh(original); state.swapSelectionOnRead = true
            precondition(access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok)
            precondition(state.selected == 2 && state.writes[1] == 1 && state.writes[2] == nil)
            precondition(state.operations.allSatisfy { $0.hasSuffix(":1") }); balanced(state)
            print("PASS: selection changes after snapshot cannot redirect write/readback to another provider")
        }
        for failure in ["torn", "drop", "recovery-fails", "reject"] {
            let (state, _, access) = fresh(original)
            if failure == "torn" || failure == "recovery-fails" { state.corruptAt = [1] }
            if failure == "drop" { state.dropAt = [1] }
            if failure == "recovery-fails" { state.dropAt = [2] }
            if failure == "reject" { state.rejectAt = [1] }
            let result = access.setVerifiedIslandSuppression(path: virtual, enabled: false)
            precondition(!result.ok)
            if failure == "recovery-fails" { precondition(result.message.contains("could not be verified")) }
            else { precondition(state.bytes[1] == original) }
            precondition(state.begins == 1 && state.operations.allSatisfy { $0.hasSuffix(":1") }); balanced(state)
            print("PASS: \(failure) uses the same reserved provider and never reports OFF success")
        }
        for failure in ["unreadable", "wrong-size", "changing-size", "malformed", "nonboolean", "zero"] {
            let (state, manager, access) = fresh(failure == "malformed" ? Data("bad".utf8) : failure == "nonboolean" ? try bytes(1) : failure == "zero" ? Data() : original)
            state.unreadable = failure == "unreadable"
            state.wrongSize = failure == "wrong-size"
            state.sizeChanges = failure == "changing-size"
            let read = access.readIslandSuppression(path: virtual)
            precondition(!read.ok && read.value == nil)
            precondition(!access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok)
            precondition(state.writes.isEmpty && manager.localWrites == 0); balanced(state)
            UserDefaults.standard.set(true, forKey: EagleHiddenIsland.key)
            EagleHiddenIsland.remember()
            precondition(UserDefaults.standard.bool(forKey: EagleHiddenIsland.key))
            print("PASS: \(failure) stays unknown, writes nothing and preserves remembered ON")
        }
        do {
            let (state, manager, access) = fresh()
            state.failListing = true
            precondition(!access.readIslandSuppression(path: virtual).ok)
            precondition(!access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok)
            precondition(manager.localWrites == 0 && state.writes.isEmpty)
            state.failListing = false; state.listedName = false
            let missing = access.readIslandSuppression(path: virtual)
            precondition(missing.ok && missing.value == false)
            precondition(access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok && manager.localWrites == 0)
            precondition(access.setVerifiedIslandSuppression(path: virtual, enabled: true).ok)
            precondition(state.writes[1] == 1); balanced(state)
            print("PASS: failed parent listing is unknown; successful absent-name listing allows OFF no-op and verified ON creation")
        }
        do {
            let (state, manager, access) = fresh(original)
            state.target = root.appendingPathComponent("local-parent-visible-but-provider-only.plist").path
            state.unreadable = true; state.failListing = true
            precondition(!FileManager.default.fileExists(atPath: state.target))
            precondition(!access.readIslandSuppression(path: state.target).ok)
            precondition(!access.setVerifiedIslandSuppression(path: state.target, enabled: false).ok)
            precondition(manager.localWrites == 0 && state.writes.isEmpty)
            UserDefaults.standard.set(true, forKey: EagleHiddenIsland.key)
            fileloc.springboard = fileloc(rawValue: state.target)
            EagleHiddenIsland.remember()
            precondition(UserDefaults.standard.bool(forKey: EagleHiddenIsland.key))
            balanced(state)
            print("PASS: positive provider size plus unreadable bytes overrides empty local parent; OFF cannot claim absence")
        }
        do {
            let (state, manager, access) = fresh(original)
            state.rejectBegin = true
            precondition(!access.readIslandSuppression(path: virtual).ok)
            precondition(!access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok)
            precondition(state.operations.isEmpty && state.begins == 0 && state.ends == 0 && manager.localWrites == 0)
            state.rejectBegin = false; state.advanceGenerationOnCapture = true
            precondition(!access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok)
            precondition(state.operations.isEmpty && manager.localWrites == 0)
            state.advanceGenerationOnCapture = false; manager.unsafeWrite = true
            precondition(!access.setVerifiedIslandSuppression(path: virtual, enabled: false).ok && state.writes.isEmpty)
            balanced(state)
            print("PASS: stale/busy reservation and unsafe local targets never enter provider writes")
        }
        do {
            let (state, manager, access) = fresh(original)
            _ = access.readCompleteCache(path: virtual, maximumSize: 1024)
            _ = access.getPreference(path: virtual, key: "unrelated")
            _ = access.writeCache(path: virtual, data: Data([1]))
            precondition(state.operations.isEmpty && state.begins == 0 && manager.snapshots == 0 && manager.localWrites == 1)
            print("PASS: generic preference/cache reads and MobileGestalt writes retain no-VFS policy")
        }
        do {
            let (state, manager, _) = fresh(original)
            let hide = HideFixture(manager)
            hide.readSystemIslandSetting()
            precondition(hide.systemIslandSuppressed && !hide.islandReadFailed)
            hide.updateSystemIslandSuppression(false)
            precondition(!hide.systemIslandSuppressed && !hide.islandReadFailed && hide.notice?.offersRespring == true)
            precondition(!UserDefaults.standard.bool(forKey: EagleHiddenIsland.key))
            let off = try dictionary(state)
            precondition(off[key] == nil && manager.restarts == 0)
            state.unreadable = true
            hide.systemIslandSuppressed = true
            hide.readSystemIslandSetting()
            precondition(hide.islandReadFailed && hide.systemIslandSuppressed)
            let writes = state.writes[1]
            hide.updateSystemIslandSuppression(false)
            precondition(state.writes[1] == writes)
            balanced(state)
            print("PASS: actual Hide methods use verified provider OFF; unreadable status preserves prior display and blocks mutation")
        }
    }
}
'''.replace('METHODS', methods)

with tempfile.TemporaryDirectory(prefix='eagle-island-suppression-') as directory:
    folder = Path(directory)
    checks = folder / 'Checks.swift'
    checks.write_text(swift)
    binary = folder / 'verify'
    sources = [
        'EagleCore/Access/EagleVFSReadAccess.swift',
        'EagleCore/Access/EagleVFSWriteAccess.swift',
        'EagleCore/Files/EagleFileBrowserReadReservation.swift',
        'EagleServices/Files/EagleFileBrowserReadWorker.swift',
        'EagleServices/Files/EagleVerifiedFileTransaction.swift',
        'EagleServices/Preferences/EaglePropertyListService.swift',
        'EagleServices/Preferences/EagleMobileGestaltAccess.swift',
        'views/new/EagleHiddenIsland.swift',
    ]
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        *[str(src / source) for source in sources], str(checks), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=30)
