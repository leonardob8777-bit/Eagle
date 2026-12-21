#!/usr/bin/env python3
"""Check Whitelist access extraction with recording callbacks only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from project_banner_test_support import project_previous_project_banner

from host_access_contract import normalize_tweaks_host, assert_tweaks_host_gate_scope

root = Path(__file__).resolve().parents[1]
reference = '9aaae00'
path = app_source_path('views/tweaks/WhitelistView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/WhitelistView.swift'], cwd=root, text=True)
current = (root / path).read_text()
start_old = '        guard let data = try? PropertyListSerialization.data('
start_new = '        let result = EagleWhitelistPatch.apply(targets: files)'
end = '        loadall()\n    }'
assert before.count(start_old) == 1 and current.count(start_new) == 1
assert before.count(end) == 1 and current.count(end) == 1
before = before[:before.index(start_old)] + '<patch service>\n' + before[before.index(end):]
current = current[:current.index(start_new)] + '<patch service>\n' + current[current.index(end):]
assert before == project_previous_project_banner(current), 'Whitelist readiness, actions, file order, readback or UI changed'
path = app_source_path('views/tweaks/TweaksView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/TweaksView.swift'], cwd=root, text=True)
assert normalize_tweaks_host(before) == project_previous_manager_name((root / path).read_text())
assert_tweaks_host_gate_scope((root / path).read_text())
print('PASS: exact Whitelist screen/host parity outside access substitutions', flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, Data)] = []
    var result = false
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes.append((target, data))
        return result
    }
}
@main struct Tests {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleWhitelistAccess.legacy(manager: manager)
        precondition(!access.isSandboxReady && !access.isVFSReady && manager.writes.isEmpty)
        precondition(access.objectWillChange === manager.objectWillChange)
        manager.sbxready = true
        precondition(access.isSandboxReady && !access.isVFSReady)
        manager.vfsready = true
        precondition(access.isSandboxReady && access.isVFSReady)
        manager.sbxready = false
        precondition(!access.isSandboxReady && access.isVFSReady)
        let data = Data([1, 2, 3])
        precondition(!access.overwriteWithVFS(path: "/target", data: data))
        manager.result = true
        precondition(access.overwriteWithVFS(path: "/other", data: Data()))
        precondition(manager.writes.count == 2 && manager.writes[0].0 == "/target")
        precondition(manager.writes[0].1 == data && manager.writes[1].0 == "/other" && manager.writes[1].1.isEmpty)
        precondition(other.writes.isEmpty)
        print("PASS: live sandbox/VFS readiness, publisher, exact bytes, paths and result forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-whitelist-access-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleWhitelistAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
