#!/usr/bin/env python3
"""Check the current Eagle passcode screen access and navigation contract."""
from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]


def source(relative):
    return (root / app_source_path(relative)).read_text()


def require_count(content, fragment, count, path):
    actual = content.count(fragment)
    assert actual == count, f'{path}: expected {count} of {fragment!r}, found {actual}'


passcode_path = 'views/tweaks/passcode/PasscodeView.swift'
explore_path = 'views/tweaks/passcode/PasscodeExploreView.swift'
passcode = source(passcode_path)
explore = source(explore_path)

# The screens receive one capability boundary; only the composition routes know
# about the app manager. Check behavior-bearing bindings, not whole UI snapshots.
for path, content in ((passcode_path, passcode), (explore_path, explore)):
    assert not re.search(r'\b(?:mgr|laramgr|EagleAccessManager)\b', content), path
require_count(passcode, '@ObservedObject var access: EaglePasscodeScreenAccess', 1, passcode_path)
require_count(passcode, 'init(access: EaglePasscodeScreenAccess, initialImportURL: URL? = nil)', 1, passcode_path)
require_count(passcode, 'self.access = access', 1, passcode_path)
require_count(passcode, 'ObservedObject(wrappedValue: access.originalThemeManager)', 1, passcode_path)
require_count(passcode, 'ObservedObject(wrappedValue: access.alternativeThemeManager)', 1, passcode_path)
require_count(passcode, 'private var passcodeThemeManager: EaglePasscodeThemeManager { access.themeManager }', 1, passcode_path)
# Without access there is only the line that says so: nothing that applies, uses or restores is drawn.
require_count(passcode, 'EagleApplyBar(ready: access.isReady || isunsupported())', 1, passcode_path)
bar = passcode.split('    private func actionBar(', 1)[1].split('    private var notice: some View {', 1)[0]
allowed, denied = bar.split('            if access.isReady {', 1)[1].split('            } else {\n                Button {} label: {', 1)
for action in ('await useStyle(style)', 'applyTheme()', 'showRestoreConfirmation = true'):
    require_count(bar, action, 1, passcode_path)
    assert action in allowed and action not in denied, f'{action} must need access'
assert '.disabled(true)' in denied, passcode_path
require_count(passcode, 'EaglePasscodeTelephonyCache.resolve(record: access.record)', 1, passcode_path)
require_count(passcode, 'access.restoreCachePath(record: access.record)', 1, passcode_path)
require_count(passcode, 'EaglePasscodeCarousel(styles: styles, chosen: chosen, gallery: styleGallery) {', 1, passcode_path)
assert 'access.record("applied ' in passcode and 'access.record("failed ' in passcode, passcode_path


def action_sections(content):
    markers = ('    func applyTheme() {', '    func restoreTheme() {',
               '    private func showStatus(')
    for marker in markers:
        require_count(content, marker, 1, passcode_path)
    positions = [content.index(marker) for marker in markers]
    assert positions == sorted(positions), 'Passcode Apply/Restore method order changed'
    return content[positions[0]:positions[1]], content[positions[1]:positions[2]]


def check_action_guards(content):
    apply, restore = action_sections(content)
    for label, method, write, resolver in (
        ('Apply', apply, 'passcodeThemeManager.applyImage(',
         'EaglePasscodeTelephonyCache.resolve(record: access.record)'),
        ('Restore', restore,
         'passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets)',
         'access.restoreCachePath(record: access.record)'),
    ):
        require_count(method, 'guard access.isReady else {', 1, label)
        require_count(method, 'EaglePasscodeOperationGate.shared.begin()', 1, label)
        require_count(method, resolver, 1, label)
        require_count(method, write, 1, label)
        ready = method.index('guard access.isReady else {')
        gate = method.index('EaglePasscodeOperationGate.shared.begin()')
        resolve = method.index(resolver)
        assert ready < gate < resolve < method.index(write), f'{label}: access gate must precede file effects'
        assert 'return' in method[ready:gate], f'{label}: unavailable access must return'
    assert apply.index('preflightFirstBackups(targetPaths: selectedPaths)') < apply.index(
        'passcodeThemeManager.applyImage('
    ), 'Apply backups must precede writes'
    assert 'expectedCurrent: preflightSnapshots[path]' in apply, (
        'Each digit must still match the preflight snapshot before its write'
    )


check_action_guards(passcode)
for action in ('Apply', 'Restore'):
    before = 'guard access.isReady else {'
    apply, restore = action_sections(passcode)
    section = apply if action == 'Apply' else restore
    changed = passcode.replace(section, section.replace(before, 'guard true else {', 1), 1)
    try:
        check_action_guards(changed)
    except AssertionError:
        pass
    else:
        raise AssertionError(f'{action}: removed Prepare guard was accepted')

# The styles are only shown there: what is used or applied is decided by the screen, behind its own bar.
assert not re.search(r'EaglePasscodeScreenAccess|EagleApplyBar|downloadAndImport|applyTheme|restoreTheme', explore), explore_path

bindings = (
    ('views/tweaks/TweaksView.swift', 'PasscodeView(access: .legacy(manager: mgr))', 1),
    ('views/new/EagleHomeView.swift', 'PasscodeView(access: passcodeAccess)', 2),
    ('views/styles/CompleteStylesView.swift', 'PasscodeView(access: .legacy(manager: mgr))', 1),
)
for path, call, count in bindings:
    content = source(path)
    require_count(content, 'PasscodeView(', count, path)
    require_count(content, call, count, path)
legacy_tweaks = source('views/tweaks/TweaksView.swift')
assert 'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))\n                            .disabled(!mgr.sbxready)' not in legacy_tweaks, 'Passcode must open for the alternative access probe'

app = source('EagleApp.swift')
shell = source('views/new/EagleAppShellView.swift')
home = source('views/new/EagleHomeView.swift')
require_count(app, 'private let passcodeAccess = EaglePasscodeScreenAccess.legacy(manager: .shared)', 1, 'EagleApp.swift')
require_count(app, 'EagleAppShellView(passcodeAccess: passcodeAccess)', 1, 'EagleApp.swift')
require_count(shell, 'EagleHomeView(passcodeAccess: passcodeAccess)', 1, 'EagleAppShellView.swift')
require_count(home, 'let passcodeAccess: EaglePasscodeScreenAccess', 1, 'EagleHomeView.swift')
print('PASS: Eagle passcode screen contract and all four navigation bindings', flush=True)

swift = r'''
import Combine
import Foundation
nonisolated enum EaglePasscodeTelephonyCache {
    static func resolve(record: (String) -> Void) -> String? { nil }
}
final class TestLogger {
    var timeline: [String] = []
    func log(_ value: String) { timeline.append(value) }
    func flushToDisk() { timeline.append("flush") }
}
let globallogger = TestLogger()
final class EaglePasscodeOperationGate {
    static let shared = EaglePasscodeOperationGate()
    var isBusy = false
}

final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    var messages: [String] = []
    var file = Data("first".utf8)
    var reads = 0
    var writes = 0
    var restartMenus = 0
    func respring() { restartMenus += 1; globallogger.timeline.append("menu") }
    func logmsg(_ value: String) { messages.append(value) }
    func vfssize(path: String) -> Int64 { Int64(file.count) }
    func vfsread(path: String, maxSize: Int) -> Data? {
        reads += 1
        return file
    }
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        writes += 1
        file = data
        return (true, "written")
    }
}

final class EaglePasscodeThemeManager {
    static let shared = EaglePasscodeThemeManager()
    var isApplying = false
    let fileAccess: EaglePasscodeFileAccess
    init(fileAccess: EaglePasscodeFileAccess = .live) {
        self.fileAccess = fileAccess
    }
}

@main struct Checks {
    static func main() {
        let manager = EagleAccessManager.shared
        let other = EagleAccessManager()
        let access = EaglePasscodeScreenAccess.legacy(manager: manager)
        let otherAccess = EaglePasscodeScreenAccess.legacy(manager: other)
        precondition(access.themeManager === EaglePasscodeThemeManager.shared)
        precondition(otherAccess.themeManager !== EaglePasscodeThemeManager.shared)
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(!access.isReady && manager.messages.isEmpty)
        manager.sbxready = true
        precondition(access.isReady)
        let target = "/passcode-capability-unavailable-\(UUID().uuidString)"
        precondition(access.fileAccess.read(target, 64) == Data("first".utf8))
        precondition(manager.reads == 1 && other.reads == 0)
        other.file = Data("alternate".utf8)
        precondition(otherAccess.themeManager.fileAccess.read(target, 64) == other.file)
        precondition(other.reads == 1 && manager.reads == 1)
        precondition(otherAccess.themeManager.fileAccess.write(target, Data("other-theme".utf8)).ok)
        precondition(other.writes == 1 && manager.writes == 0)
        precondition(access.themeManager.fileAccess.write(target, Data("second".utf8)).ok)
        precondition(manager.writes == 1 && other.writes == 1)
        precondition(access.fileAccess.read(target, 64) == Data("second".utf8))
        access.record("applied 5 -> /target")
        access.record("failed /other")
        precondition(manager.messages == ["applied 5 -> /target", "failed /other"])
        manager.sbxready = false
        precondition(!access.isReady)
        other.sbxready = true
        precondition(otherAccess.isReady && !access.isReady)
        precondition(other.messages.isEmpty && other.sbxready)
        precondition(globallogger.timeline.isEmpty && manager.restartMenus == 0 && other.restartMenus == 0,
                     "Construction, file actions and observation never present reload options")
        precondition(access.canReloadVisualInterface && !access.requestVisualReload(operationID: "notready"))
        manager.sbxready = true
        EaglePasscodeOperationGate.shared.isBusy = true
        precondition(!access.requestVisualReload(operationID: "busy"))
        EaglePasscodeOperationGate.shared.isBusy = false
        access.themeManager.isApplying = true
        precondition(!access.requestVisualReload(operationID: "applying"))
        access.themeManager.isApplying = false
        precondition(globallogger.timeline.isEmpty, "Rejected reload requests have no side effects")
        precondition(access.requestVisualReload(operationID: "confirmed"))
        precondition(manager.restartMenus == 1 && other.restartMenus == 0,
                     "Explicit reload options use the selected manager")
        precondition(globallogger.timeline.count == 3 &&
                     globallogger.timeline[0].contains("op=confirmed stage=reload.request action=present-respring-menu visibleEffect=unverified") &&
                     globallogger.timeline[1] == "flush" && globallogger.timeline[2] == "menu",
                     "Persist the explicit request before presenting the menu; visible effect remains unverified")
        precondition(otherAccess.requestVisualReload(operationID: "other-confirmed") &&
                     manager.restartMenus == 1 && other.restartMenus == 1,
                     "An independently supplied manager keeps its own reload action")
        print("PASS: passcode gate, theme manager, files and diagnostics use the selected manager")
        print("PASS: readiness/busy/applying guards, selected reload manager and log→flush→menu ordering; no automatic reload")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-passcode-screen-access-') as directory:
    folder = Path(directory)
    test = folder / 'Checks.swift'
    test.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Passcode/EaglePasscodeFileAccess.swift')),
        str(root / app_source_path('EagleServices/Passcode/EaglePasscodeScreenAccess.swift')),
        str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
