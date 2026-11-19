#!/usr/bin/env python3
"""Check the font access boundary with recording callbacks and no system writes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from manager_name_test_support import require_no_manager_dependency

from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = 'affcaf8'
path = app_source_path('views/tweaks/FontPicker.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/FontPicker.swift'], cwd=root, text=True)
changes = [
    ('@ObservedObject var mgr: laramgr', '@ObservedObject var access: EagleFontAccess', 3),
    ('repofontrow(mgr: mgr,', 'repofontrow(access: access,', 1),
    ('repoemojirow(mgr: mgr,', 'repoemojirow(access: access,', 1),
    ('mgr.logmsg(', 'access.record(', 8),
    ('mgr.vfsoverwritefromlocalpath(', 'access.write(', 3),
    ('mgr.respring()', 'access.requestRespring()', 1),
]
for old, new, count in changes:
    assert before.count(old) == count, (old, before.count(old))
    before = before.replace(old, new)
old = '            \t\taccess.record("emoji font must be .ttc, got .\\(localurl.pathExtension)")'
new = '                access.record("emoji font must be .ttc, got .\\(localurl.pathExtension)")'
assert before.count(old) == 1
before = before.replace(old, new)
assert before == subprocess.check_output(['git', 'show', f'e0a867d:lara/views/tweaks/FontPicker.swift'], cwd=root, text=True), \
    'Font access cut changed UI, file operations, notifications or messages'
current = (root / path).read_text()
assert current.count('@ObservedObject var access: EagleFontAccess') == 3
require_no_manager_dependency(current)
assert 'mgr.' not in current
host_path = app_source_path('views/tweaks/TweaksView.swift')
host = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/TweaksView.swift'], cwd=root, text=True)
old = 'FontPicker(mgr: mgr)'
assert host.count(old) == 1
assert normalize_tweaks_host(host.replace(old, 'FontPicker(access: .legacy(manager: mgr))')) == project_previous_manager_name((root / host_path).read_text())
print('PASS: Font Picker and host parity outside access substitutions', flush=True)

swift = r'''
import Combine
import Foundation

@MainActor final class EagleAccessManager: ObservableObject {
    @Published var vfsready = false
    var writes: [(String, String)] = []
    var messages: [String] = []
    var respringCount = 0
    var result = false

    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        writes.append((target, source))
        return result
    }
    func logmsg(_ message: String) { messages.append(message) }
    func respring() { respringCount += 1 }
}

@main struct Checks {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleFontAccess.legacy(manager: manager)
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(!access.isReady && manager.writes.isEmpty && manager.messages.isEmpty)
        precondition(!access.write(target: "/font", source: "/source"))
        precondition(manager.writes.count == 1 && manager.writes[0].0 == "/font" && manager.writes[0].1 == "/source")
        manager.vfsready = true
        manager.result = true
        precondition(access.isReady)
        precondition(access.write(target: "/emoji", source: "/emoji.ttc"))
        precondition(manager.writes.count == 2 && manager.writes[1].0 == "/emoji")
        precondition(manager.writes[1].1 == "/emoji.ttc")
        access.record("font changed")
        access.record("emoji changed")
        precondition(manager.messages == ["font changed", "emoji changed"])
        precondition(manager.respringCount == 0)
        access.requestRespring()
        precondition(manager.respringCount == 1)
        precondition(other.writes.isEmpty && other.messages.isEmpty && other.respringCount == 0)
        print("PASS: live readiness, publisher, exact writes/results, logging and explicit respring forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-font-access-') as directory:
    folder = Path(directory)
    source = folder / 'Checks.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Fonts/EagleFontAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
