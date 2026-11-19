#!/usr/bin/env python3
"""Verify SystemColor extraction without reading or modifying system resources."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name

from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = '3476a10'
path = app_source_path('views/tweaks/SystemColor.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/SystemColor.swift'], cwd=root, text=True)
for old, new in [
    ('@ObservedObject var mgr: laramgr', '@ObservedObject var access: EagleSystemColorAccess'),
    ('mgr.sbxready || mgr.vfsready', 'access.isReady'),
    ('mgr.lara_overwritefile(target: syspath, source: tmp)', 'access.writeColors(target: syspath, source: tmp)'),
]:
    assert before.count(old) == 1, old
    before = before.replace(old, new)
# Parser extraction is verified separately against its pre-cut implementation.
start = before.index('struct carcolorentry {')
end = before.index('struct entry: Identifiable {')
before = (before[:start] + before[end:]).replace('carcolorentry', 'EagleSystemColorEntry').replace('carparser.parse', 'EagleSystemColorArchive.parse')
current = (root / path).read_text()
# The in-memory patch operation has its own byte-preservation and failure tests.
for label, start in [('before', '        guard entries.count == parsedentries.count else {'),
                     ('current', '        do {\n            original = try EagleSystemColorPatch.prepare(')]:
    text = before if label == 'before' else current
    assert text.count(start) == 1
    end = text.index('        let tmp = NSTemporaryDirectory()', text.index(start))
    text = text[:text.index(start)] + '<patch preparation>\n' + text[end:]
    if label == 'before':
        before = text
    else:
        current = text
assert before == project_previous_manager_name(current), 'Editor, access gate, native write or temporary cleanup changed'
path = app_source_path('views/tweaks/TweaksView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/TweaksView.swift'], cwd=root, text=True)
before = before.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
before = before.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
before = before.replace('CustomView(mgr: mgr)', 'CustomView(access: .legacy(manager: mgr))')
assert before.count('SystemColor(mgr: mgr)') == 1
assert normalize_tweaks_host(before.replace('SystemColor(mgr: mgr)', 'SystemColor(access: .legacy(manager: mgr))')) == project_previous_manager_name((root / path).read_text())
print('PASS: editor, parser, validation, cleanup and host gates unchanged', flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, String, Bool)] = []
    var result = (ok: false, message: "denied")
    func lara_overwritefile(target: String, source: String, fallback_vfs: Bool = true) -> (ok: Bool, message: String) {
        writes.append((target, source, fallback_vfs))
        return result
    }
}
@main struct Tests {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let source = folder.appendingPathComponent("patched.car")
        let target = folder.appendingPathComponent("target.car")
        let bytes = Data([0, 17, 31, 255])
        try bytes.write(to: source)
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleSystemColorAccess.legacy(manager: manager)
        precondition(manager.writes.isEmpty && !access.isReady)
        precondition(access.objectWillChange === manager.objectWillChange)
        for flags in [(true, false), (false, true), (true, true), (false, false)] {
            manager.sbxready = flags.0
            manager.vfsready = flags.1
            precondition(access.isReady == (flags.0 || flags.1))
        }
        precondition(manager.writes.isEmpty)
        let failed = access.writeColors(target: target.path, source: source.path)
        precondition(!failed.ok && failed.message == "denied" && manager.writes.count == 1)
        manager.result = (true, "recorded")
        let passed = access.writeColors(target: target.path, source: source.path)
        precondition(passed.ok && passed.message == "recorded" && manager.writes.count == 2)
        precondition(manager.writes.allSatisfy { $0.0 == target.path && $0.1 == source.path && $0.2 })
        precondition(other.writes.isEmpty)
        let after = try Data(contentsOf: source)
        precondition(after == bytes && !FileManager.default.fileExists(atPath: target.path))
        print("PASS: live readiness, observation, exact paths, VFS fallback, results and no implicit write or cleanup")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-system-color-access-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/System/EagleSystemColorAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
