#!/usr/bin/env python3
"""Verify SystemColor first-copy baseline and target readback boundary."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/SystemColor.swift")).read_text()
access = (root / app_source_path("EagleServices/System/EagleSystemColorAccess.swift")).read_text()
host = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
assert "access.saveBaselineIfMissing(" in view
assert "access.verifiedBaseline(" in view
assert view.count("access.writeVerifiedColors(") == 2
assert "func restore()" in view and "backupReady" in view
assert 'SystemColor(access: .legacy(manager: mgr))' in host
assert "EagleVerifiedFileTransaction.run(" in access
assert 'NSTemporaryDirectory() + "patched.car"' not in view
print("PASS: SystemColor baseline, verified Apply/Restore and unique temporary writes", flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, String, Bool)] = []
    var result = (ok: false, message: "denied")
    var writeToDisk = false
    var partialNext = false
    var vfsData = Data([1, 2])
    var reportedSize: Int64?
    func vfssize(path: String) -> Int64 { reportedSize ?? Int64(vfsData.count) }
    func vfsread(path: String, maxSize: Int) -> Data? { vfsData }
    func overwriteFile(target: String, source: String, fallback_vfs: Bool = true) -> (ok: Bool, message: String) {
        writes.append((target, source, fallback_vfs))
        if result.ok && writeToDisk {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: source))) ?? Data()
            let written = partialNext ? Data([3, 4]) : data
            partialNext = false
            try? written.write(to: URL(fileURLWithPath: target))
        }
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
        let baseline = folder.appendingPathComponent("baseline.car")
        precondition(access.saveBaselineIfMissing(bytes, at: baseline, maximumSize: 16))
        precondition(access.verifiedBaseline(at: baseline, maximumSize: 16) == bytes)
        precondition(access.saveBaselineIfMissing(Data([9, 9, 9, 9]), at: baseline, maximumSize: 16))
        precondition(access.verifiedBaseline(at: baseline, maximumSize: 16) == bytes,
                     "First baseline must never be replaced")
        try Data().write(to: baseline)
        precondition(!access.saveBaselineIfMissing(bytes, at: baseline, maximumSize: 16))
        precondition(access.verifiedBaseline(at: baseline, maximumSize: 16) == nil,
                     "Invalid existing baseline must never be replaced")
        try bytes.write(to: target)
        precondition(access.readCompleteColors(path: target.path, maximumSize: 3) == nil)
        precondition(access.readCompleteColors(path: target.path, maximumSize: 16) == bytes)
        manager.reportedSize = 3
        precondition(access.readCompleteColors(path: folder.appendingPathComponent("missing").path, maximumSize: 16) == nil,
                     "Truncated VFS read must fail")
        manager.reportedSize = nil
        let desired = Data([9, 8, 7, 6])
        let countBeforeUnchanged = manager.writes.count
        let falselyAccepted = access.writeVerifiedColors(target: target.path, previous: bytes,
                                                         desired: desired, maximumSize: 16)
        precondition(falselyAccepted == .unchanged && manager.writes.count == countBeforeUnchanged + 1,
                     "A successful native return without target change cannot report applied")
        let oversized = access.writeVerifiedColors(target: target.path, previous: bytes,
                                                   desired: Data(repeating: 9, count: 17), maximumSize: 16)
        precondition(oversized == .unchanged && manager.writes.count == countBeforeUnchanged + 1)
        manager.writeToDisk = true
        manager.partialNext = true
        let recovered = access.writeVerifiedColors(target: target.path, previous: bytes,
                                                   desired: desired, maximumSize: 16)
        let recoveredBytes = try Data(contentsOf: target)
        precondition(recovered == .recovered && recoveredBytes == bytes,
                     "Partial native write must restore previous archive")
        let applied = access.writeVerifiedColors(target: target.path, previous: bytes,
                                                 desired: desired, maximumSize: 16)
        let appliedBytes = try Data(contentsOf: target)
        precondition(applied == .applied && appliedBytes == desired)
        let restored = access.writeVerifiedColors(target: target.path, previous: desired,
                                                  desired: bytes, maximumSize: 16)
        let restoredBytes = try Data(contentsOf: target)
        precondition(restored == .applied && restoredBytes == bytes)
        print("PASS: first baseline, bounded read, native result, verified write, rollback and restore")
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
        str(root / app_source_path('EagleServices/Files/EagleVerifiedFileTransaction.swift')),
        str(root / app_source_path('EagleServices/System/EagleSystemColorAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
