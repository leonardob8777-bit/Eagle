#!/usr/bin/env python3
"""Verify VarClean deletion only inside temporary files and recording callbacks."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation
@main struct Tests {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data([1, 2]).write(to: child)
        let untouched = root.appendingPathComponent("untouched")
        try Data([3, 4]).write(to: untouched)
        let missing = root.appendingPathComponent("missing")
        let result = EagleVarCleanDeletion.delete(selectedPaths: [parent.path, missing.path, child.path])
        precondition(result.deletedCount == 3 && result.failures.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: parent.path))
        let untouchedBytes = try Data(contentsOf: untouched)
        precondition(untouchedBytes == Data([3, 4]))

        var probed: [String] = []
        var removed: [String] = []
        let denial = NSError(domain: "fixture", code: 41,
                             userInfo: [NSLocalizedDescriptionKey: "denied"])
        let names = ["/a", "/long/path", "/not-there"]
        let recorded = EagleVarCleanDeletion.delete(selectedPaths: names, exists: { path in
            probed.append(path)
            return path != "/not-there"
        }, remove: { path in
            removed.append(path)
            if path == "/long/path" { throw denial }
        })
        precondition(probed == ["/long/path", "/not-there", "/a"] ||
                     probed == ["/long/path", "/a", "/not-there"])
        precondition(removed == ["/long/path", "/a"])
        precondition(recorded.deletedCount == 2 && recorded.failures == ["/long/path: denied"])
        let empty = EagleVarCleanDeletion.delete(selectedPaths: [], exists: { _ in
            preconditionFailure("Empty list probed")
        }, remove: { _ in preconditionFailure("Empty list removed") })
        precondition(empty.deletedCount == 0 && empty.failures.isEmpty)
        print("PASS: nested ordering, missing path count, continued failure, exact paths and unrelated file preservation")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-varclean-deletion-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleVarCleanDeletion.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
