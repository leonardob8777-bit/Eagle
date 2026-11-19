#!/usr/bin/env python3
"""Verify local Custom Overwrite preparation using temporary fixtures only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner

root = Path(__file__).resolve().parents[1]
path = app_source_path('views/tweaks/CustomView.swift')
before = subprocess.check_output(['git', 'show', '56ce24b:lara/views/tweaks/CustomView.swift'], cwd=root, text=True)
start = before.index('        let trimmed = target.trimmingCharacters')
end = before.index('\n    }', start)
validation = before[start:end]
before = before[:start] + '        EagleCustomOverwriteFiles.validatedTargetPath(target)' + before[end:]
before = before.replace('FileManager.default.fileExists(atPath: srcpath)', 'EagleCustomOverwriteFiles.sourceExists(atPath: srcpath)')
start = before.index('        let fm = FileManager.default')
end = before.index('            mgr.logmsg("selected source:', start)
before = before[:start] + '''        do {
            let imported = try EagleCustomOverwriteFiles.importSource(url)
            srcpath = imported.path
            srcname = imported.name
''' + before[end:]
for old, new in [('@ObservedObject var mgr: laramgr', '@ObservedObject var access: EagleCustomOverwriteAccess'), ('mgr.vfsready', 'access.isReady'), ('mgr.logmsg(', 'access.record('), ('mgr.vfsoverwritefromlocalpath(target: targetPath, source: srcpath)', 'access.write(target: targetPath, source: srcpath)')]:
    before = before.replace(old, new)
assert before == project_previous_project_banner((root / path).read_text()), 'UI, logging, readiness, target gate or native write call shape changed'
print('PASS: screen parity outside local file preparation', flush=True)

swift = r'''
import Foundation
nonisolated func previousValidation(_ target: String) -> String? {
''' + validation + r'''
}
@main struct Tests {
    nonisolated static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let staging = folder.appendingPathComponent("staging", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("colors with spaces.car")
        let original = Data([0, 1, 127, 255])
        try original.write(to: source)
        let first = try EagleCustomOverwriteFiles.importSource(source, directory: staging)
        let second = try EagleCustomOverwriteFiles.importSource(source, directory: staging)
        precondition(first.name == source.lastPathComponent && second.name == first.name)
        precondition(first.path != second.path && first.path != source.path)
        for imported in [first, second] {
            let url = URL(fileURLWithPath: imported.path)
            precondition(url.deletingLastPathComponent().path == staging.path)
            precondition(url.lastPathComponent.hasPrefix("customwrite-"))
            let bytes = try Data(contentsOf: url)
            precondition(bytes == original && EagleCustomOverwriteFiles.sourceExists(atPath: imported.path))
        }
        try Data([9]).write(to: source)
        let snapshot = try Data(contentsOf: URL(fileURLWithPath: first.path))
        precondition(snapshot == original)
        let missing = folder.appendingPathComponent("missing")
        precondition(!EagleCustomOverwriteFiles.sourceExists(atPath: missing.path))
        let names = try fm.contentsOfDirectory(atPath: staging.path).sorted()
        for (url, destination) in [(missing, staging), (source, missing)] {
            do {
                _ = try EagleCustomOverwriteFiles.importSource(url, directory: destination)
                preconditionFailure("Failed import accepted")
            } catch {
                precondition((error as NSError).domain == NSCocoaErrorDomain)
            }
        }
        let afterFailure = try fm.contentsOfDirectory(atPath: staging.path).sorted()
        precondition(afterFailure == names)
        let sourceAfter = try Data(contentsOf: source)
        precondition(sourceAfter == Data([9]))
        // The existing importer also accepts directory items; preserve that behavior.
        let package = folder.appendingPathComponent("package", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try original.write(to: package.appendingPathComponent("nested"))
        let copiedPackage = try EagleCustomOverwriteFiles.importSource(package, directory: staging)
        let nested = try Data(contentsOf: URL(fileURLWithPath: copiedPackage.path).appendingPathComponent("nested"))
        precondition(nested == original)
        for target in ["", " ", "/", " / \n", "relative", "../relative", "~/file",
                       "/tmp/a", "/tmp/../", "/tmp/./a", "/tmp/a/../b", " //tmp//a ",
                       "/tmp/with space", "/tmp/é", "/../", "/tmp/.."] {
            precondition(EagleCustomOverwriteFiles.validatedTargetPath(target) == previousValidation(target))
        }
        precondition(EagleCustomOverwriteFiles.validatedTargetPath("/") == nil)
        precondition(EagleCustomOverwriteFiles.validatedTargetPath("relative") == nil)
        precondition(EagleCustomOverwriteFiles.validatedTargetPath("/tmp/a") != nil)
        print("PASS: target parity, unique copies, bytes, names, original preservation, missing source/destination and directory imports")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-custom-overwrite-files-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleCustomOverwriteFiles.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
