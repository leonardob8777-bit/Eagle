#!/usr/bin/env python3
"""Check VarClean readiness extraction without scanning or deleting paths."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path('views/tweaks/VarCleanView.swift')).read_text()
host = (root / app_source_path('views/tweaks/TweaksView.swift')).read_text()
assert '@ObservedObject var access: EagleVarCleanAccess' in view
assert 'access.canDelete' in view and 'EagleVarCleanDiscovery.loadGroups()' in view
assert '.alert("Delete Selected Items?"' in view
assert 'EagleVarCleanDeletion.mayRemoveSelectedPath(item.path)' in view
assert 'EagleVarCleanDeletion.mayRemoveSelectedPath(groups[groupidx].items[itemidx].path)' in view
assert 'EagleVarCleanDeletion.delete(selectedPaths: selectedpaths)' in view
assert 'VarCleanView(access: .legacy(manager: mgr))' in host
assert 'mgr.' not in view
print('PASS: VarClean protected selection, confirmation and injected access', flush=True)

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
