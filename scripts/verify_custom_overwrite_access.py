#!/usr/bin/env python3
"""Check Custom Overwrite access using a recording manager, without a VFS write."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = '204f084'
path = app_source_path('views/tweaks/CustomView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/CustomView.swift'], cwd=root, text=True)
for old, new, count in [
    ('@ObservedObject var mgr: laramgr', '@ObservedObject var access: EagleCustomOverwriteAccess', 1),
    ('mgr.vfsready', 'access.isReady', 1),
    ('mgr.logmsg(', 'access.record(', 4),
    ('mgr.vfsoverwritefromlocalpath(target: targetPath, source: srcpath)',
     'access.write(target: targetPath, source: srcpath)', 1),
]:
    assert before.count(old) == count, old
    before = before.replace(old, new)
assert before == project_previous_manager_name((root / path).read_text()), 'UI, import, logging, queue or write behavior changed'
path = app_source_path('views/tweaks/TweaksView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/TweaksView.swift'], cwd=root, text=True)
before = before.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
before = before.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
assert before.count('CustomView(mgr: mgr)') == 1
assert normalize_tweaks_host(before.replace('CustomView(mgr: mgr)', 'CustomView(access: .legacy(manager: mgr))')) == project_previous_manager_name((root / path).read_text())
print('PASS: Custom Overwrite screen and host parity outside access substitutions', flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var vfsready = false
    var messages: [String] = []
    var writes: [(String, String)] = []
    var result = false
    func logmsg(_ message: String) { messages.append(message) }
    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        writes.append((target, source))
        return result
    }
}
@main struct Tests {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleCustomOverwriteAccess.legacy(manager: manager)
        precondition(!access.isReady && manager.messages.isEmpty && manager.writes.isEmpty)
        precondition(access.objectWillChange === manager.objectWillChange)
        manager.vfsready = true
        precondition(access.isReady)
        manager.vfsready = false
        precondition(!access.isReady)
        access.record("selected source: test")
        precondition(manager.messages == ["selected source: test"])
        precondition(!access.write(target: "/target", source: "/source"))
        manager.result = true
        precondition(access.write(target: "/other", source: "/next"))
        precondition(manager.writes.count == 2)
        precondition(manager.writes[0].0 == "/target" && manager.writes[0].1 == "/source")
        precondition(manager.writes[1].0 == "/other" && manager.writes[1].1 == "/next")
        precondition(other.messages.isEmpty && other.writes.isEmpty)
        print("PASS: live readiness, observation, logging, exact paths and native result forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-custom-overwrite-access-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleCustomOverwriteAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
