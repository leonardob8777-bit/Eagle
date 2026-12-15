#!/usr/bin/env python3
"""Verify staged Custom Overwrite files are bounded and owned until writes finish."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/CustomView.swift")).read_text()
assert "sourceStore.adopt(" in view
assert "sourceStore.close()" in view
assert "sourceStore.beginWrite()" in view
assert "sourceStore.finishWrite()" in view

swift = r'''
import Foundation

@main struct Checks {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let staging = folder.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("colors with spaces.car")
        let original = Data([0, 1, 127, 255])
        try original.write(to: source)
        let first = try EagleCustomOverwriteFiles.importSource(source, directory: staging)
        let firstURL = URL(fileURLWithPath: first.path)
        precondition(first.name == source.lastPathComponent && firstURL.deletingLastPathComponent() == staging)
        precondition(EagleCustomOverwriteFiles.sourceExists(atPath: first.path),
                     "Valid staged source must keep the overwrite action enabled")
        precondition(EagleCustomOverwriteFiles.readCompleteSource(atPath: first.path, maximumSize: 4) == original)
        precondition(EagleCustomOverwriteFiles.readCompleteSource(
            atPath: first.path, maximumSize: EagleCustomOverwriteFiles.maximumSourceSize + 1) == nil,
            "A caller cannot lift the source memory limit")
        try Data([9]).write(to: source)
        precondition(EagleCustomOverwriteFiles.readCompleteSource(atPath: first.path, maximumSize: 4) == original,
                     "Staged copy must not follow changes to the picker source")

        let store = EagleCustomOverwriteSourceStore()
        store.adopt(firstURL)
        let second = try EagleCustomOverwriteFiles.importSource(source, directory: staging)
        let secondURL = URL(fileURLWithPath: second.path)
        store.adopt(secondURL)
        precondition(!FileManager.default.fileExists(atPath: first.path), "Replaced staging copy removed")
        precondition(store.beginWrite() == second.path)
        let third = try EagleCustomOverwriteFiles.importSource(source, directory: staging)
        let thirdURL = URL(fileURLWithPath: third.path)
        store.adopt(thirdURL)
        precondition(FileManager.default.fileExists(atPath: second.path),
                     "In-flight source must remain alive after replacement")
        store.close()
        precondition(store.isClosed && FileManager.default.fileExists(atPath: second.path) &&
                     FileManager.default.fileExists(atPath: third.path),
                     "Dismissal cannot delete in-flight or newly selected staging copies prematurely")
        store.finishWrite()
        precondition(!FileManager.default.fileExists(atPath: second.path) &&
                     !FileManager.default.fileExists(atPath: third.path) && store.beginWrite() == nil,
                     "All owned staged files cleaned after the operation")

        let missing = folder.appendingPathComponent("missing")
        let directory = folder.appendingPathComponent("package", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let empty = folder.appendingPathComponent("empty")
        try Data().write(to: empty)
        let oversized = folder.appendingPathComponent("oversized")
        try Data(repeating: 1, count: 5).write(to: oversized)
        for rejected in [missing, directory, link, empty] {
            precondition(!EagleCustomOverwriteFiles.sourceExists(atPath: rejected.path),
                         "Invalid or replaced staged source must not enable overwrite: \(rejected.path)")
        }
        let aboveDefaultLimit = folder.appendingPathComponent("above-default-limit")
        try Data().write(to: aboveDefaultLimit)
        let handle = try FileHandle(forWritingTo: aboveDefaultLimit)
        try handle.truncate(atOffset: UInt64(EagleCustomOverwriteFiles.maximumSourceSize + 1))
        try handle.close()
        precondition(!EagleCustomOverwriteFiles.sourceExists(atPath: aboveDefaultLimit.path),
                     "Oversized staged source must not enable overwrite")
        for rejected in [missing, directory, link, empty, oversized] {
            do {
                _ = try EagleCustomOverwriteFiles.importSource(rejected, directory: staging,
                    maximumSize: 4)
                preconditionFailure("Invalid source accepted: \(rejected.path)")
            } catch EagleCustomOverwriteFiles.SourceError.invalidSource {}
        }
        let remaining = try FileManager.default.contentsOfDirectory(atPath: staging.path)
        precondition(remaining.isEmpty,
                     "Rejected imports leave no staged copies")
        precondition(EagleCustomOverwriteFiles.validatedTargetPath("/") == nil)
        precondition(EagleCustomOverwriteFiles.validatedTargetPath("relative") == nil)
        precondition(EagleCustomOverwriteFiles.validatedTargetPath("/tmp/test") == "/tmp/test")
        print("PASS: bounded source, symlink rejection, snapshots, replacement and dismissal cleanup")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-custom-overwrite-files-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Files/EagleCustomOverwriteFiles.swift")),
        str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
