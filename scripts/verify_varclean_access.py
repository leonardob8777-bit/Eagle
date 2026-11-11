#!/usr/bin/env python3
"""Check VarClean readiness extraction without scanning or deleting paths."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
reference = 'a0e191e'
path = 'lara/views/tweaks/VarCleanView.swift'
before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
changes = [
    ('@ObservedObject private var mgr = laramgr.shared', '@ObservedObject var access: EagleVarCleanAccess'),
    ('private var cleanupok: Bool { mgr.sbxready }', 'private var cleanupok: Bool { access.canDelete }'),
]
for old, new in changes:
    assert before.count(old) == 1, old
    before = before.replace(old, new)
start = before.index('        let selectedpaths = groups')
end = before.index('        if failures.isEmpty {', start)
before = before[:start] + '''        let selectedpaths = groups
            .flatMap(\\.items)
            .filter(\\.isselected)
            .map(\\.path)
        let result = EagleVarCleanDeletion.delete(selectedPaths: selectedpaths)
        let deletedcount = result.deletedCount
        let failures = result.failures

''' + before[end:]
assert before == (root / path).read_text(), 'VarClean scan, selection, confirmation or status changed'
path = 'lara/views/tweaks/TweaksView.swift'
before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
assert before.count('VarCleanView()') == 1
assert before.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))') == (root / path).read_text()
print('PASS: exact scan, selection, confirmation, status and host parity', flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class laramgr: ObservableObject {
    @Published var sbxready = false
}
@main struct Tests {
    @MainActor static func main() {
        let manager = laramgr()
        let other = laramgr()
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
        str(root / 'lara/EagleServices/Files/EagleVarCleanAccess.swift'),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
