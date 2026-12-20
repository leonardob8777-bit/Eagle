#!/usr/bin/env python3
"""Check passcode screen access extraction without touching passcode files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name

root = Path(__file__).resolve().parents[1]
reference = '3dfbaf2'


def exact_changes(path, changes, expected_commit=None):
    before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
    for old, new, count in changes:
        assert before.count(old) == count, (path, old, before.count(old))
        before = before.replace(old, new)
    current = (root / app_source_path(path.removeprefix('lara/'))).read_text() if expected_commit is None else subprocess.check_output(
        ['git', 'show', f'{expected_commit}:{path}'], cwd=root, text=True
    )
    if expected_commit is None and path.endswith('PasscodeExploreView.swift'):
        before = before.replace('LaraL10n', 'EagleLocalization')
    if expected_commit is None:
        before = before.replace("PasscodeGalleryManager", "EaglePasscodeGalleryStore")
        before = before.replace("LaraRemoteMediaPreview(", "EagleGalleryMediaPreview(")
    assert before == project_previous_manager_name(current), path


exact_changes('lara/views/tweaks/passcode/PasscodeView.swift', [
    ('@ObservedObject var mgr: laramgr', '@ObservedObject var access: EaglePasscodeScreenAccess', 1),
    ('init(mgr: laramgr, initialImportURL: URL? = nil)',
     'init(access: EaglePasscodeScreenAccess, initialImportURL: URL? = nil)', 1),
    ('self.mgr = mgr', 'self.access = access', 1),
    ('mgr.sbxready', 'access.isReady', 6),
    ('mgr.logmsg(', 'access.record(', 4),
    ('PasscodeStyleSheet(theme: theme, gallery: styleGallery)',
     'PasscodeStyleSheet(theme: theme, gallery: styleGallery, access: access)', 1),
    ('PasscodeExploreView(mgr: mgr)', 'PasscodeExploreView(access: access)', 1),
], expected_commit='d6e0a67')
current_passcode = (root / app_source_path('views/tweaks/passcode/PasscodeView.swift')).read_text()
assert '@ObservedObject var access: EaglePasscodeScreenAccess' in current_passcode
assert 'ObservedObject(wrappedValue: access.themeManager)' in current_passcode
assert 'mgr.sbxready' not in current_passcode and 'mgr.logmsg(' not in current_passcode
exact_changes('lara/views/tweaks/passcode/PasscodeExploreView.swift', [
    ('@ObservedObject var mgr: laramgr', '@ObservedObject var access: EaglePasscodeScreenAccess', 1),
    ('@ObservedObject private var mgr = laramgr.shared',
     '@ObservedObject var access: EaglePasscodeScreenAccess', 1),
    ('mgr.sbxready', 'access.isReady', 1),
    ('PasscodeStyleSheet(theme: theme, gallery: gallery)',
     'PasscodeStyleSheet(theme: theme, gallery: gallery, access: access)', 1),
    ('    @ObservedObject var gallery: PasscodeGalleryManager\n'
     '    let onUse: () -> Void\n'
     '    @Environment(\\.dismiss) private var dismiss\n'
     '    @ObservedObject var access: EaglePasscodeScreenAccess',
     '    @ObservedObject var gallery: PasscodeGalleryManager\n'
     '    @ObservedObject var access: EaglePasscodeScreenAccess\n'
     '    let onUse: () -> Void\n'
     '    @Environment(\\.dismiss) private var dismiss', 1),
    # Visual polish only: Eagle's own loading mark and the compact gallery placeholder.
    ('ProgressView().controlSize(.large)', 'EagleMarkSpinner(size: 34, color: .secondary)', 1),
    ('ProgressView().tint(.white)', 'EagleMarkSpinner(size: 22, color: .white)', 1),
    ('showsRetry: false\n                    )',
     'showsRetry: false,\n                        compactPlaceholder: true\n                    )', 1),
])
for path in (
    'lara/views/tweaks/TweaksView.swift',
    'lara/views/new/EagleHomeView.swift',
    'lara/views/styles/CompleteStylesView.swift',
):
    before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
    expected = [
        line.replace('PasscodeView(mgr: mgr)', 'PasscodeView(access: .legacy(manager: mgr))')
        for line in before.splitlines() if 'PasscodeView(' in line
    ]
    if path.endswith('EagleHomeView.swift'):
        expected = [line.replace('.legacy(manager: mgr)', 'passcodeAccess').replace('markSeen("passcode")', 'markSeen(.passcode)') for line in expected]
    actual = [line for line in (root / app_source_path(path.removeprefix('lara/'))).read_text().splitlines() if 'PasscodeView(' in line]
    assert expected and actual == expected, (path, actual, expected)
app = (root / app_source_path('EagleApp.swift')).read_text()
shell = (root / app_source_path('views/new/EagleAppShellView.swift')).read_text()
assert 'private let passcodeAccess = EaglePasscodeScreenAccess.legacy(manager: .shared)' in app
assert 'EagleAppShellView(passcodeAccess: passcodeAccess)' in app
assert 'EagleHomeView(passcodeAccess: passcodeAccess)' in shell
print('PASS: passcode screen parity and all four navigation bindings', flush=True)

swift = r'''
import Combine
import Foundation

final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    var messages: [String] = []
    var file = Data("first".utf8)
    var reads = 0
    var writes = 0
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
        print("PASS: passcode gate, theme manager, files and diagnostics use the selected manager")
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
