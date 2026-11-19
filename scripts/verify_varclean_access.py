#!/usr/bin/env python3
"""Check VarClean readiness extraction without scanning or deleting paths."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = '1ee1434'
path = app_source_path('views/tweaks/VarCleanView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/VarCleanView.swift'], cwd=root, text=True)
before = before[:before.index('nonisolated private struct varcleanmatch:')] + before[before.index('struct VarCleanView: View {'):]
before = before[:before.index('nonisolated private func loadvarcleangroups()')].rstrip() + '\n'
before = before.replace('loadvarcleangroups()', 'EagleVarCleanDiscovery.loadGroups()')
before = before.replace('varcleangroup', 'EagleVarCleanGroup')
assert before == project_previous_manager_name((root / path).read_text()), 'VarClean scan, selection, confirmation or status changed'
path = app_source_path('views/tweaks/TweaksView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/TweaksView.swift'], cwd=root, text=True)
before = before.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
assert normalize_tweaks_host(before) == project_previous_manager_name((root / path).read_text())
print('PASS: exact scan, selection, confirmation, status and host parity', flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
}
@main struct Tests {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleVarCleanAccess.legacy(manager: manager)
        precondition(!access.canDelete)
        precondition(access.objectWillChange === manager.objectWillChange)
        manager.sbxready = true
        precondition(access.canDelete)
        manager.sbxready = false
        precondition(!access.canDelete)
        other.sbxready = true
        precondition(!access.canDelete)
        print("PASS: live sandbox readiness and supplied-manager observation without side effects")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-varclean-access-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleVarCleanAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
