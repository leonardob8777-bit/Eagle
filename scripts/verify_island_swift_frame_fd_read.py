#!/usr/bin/env python3
"""Exercise Island's production bounded FD reader and its package binding."""
from pathlib import Path
import os
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / app_source_path("EagleAdapters/IslandGallery/EagleIslandGalleryPackage.swift")).read_text()
MARKER = "nonisolated enum EagleIslandVerifiedFrameReader {"
assert MARKER in SOURCE, "RED: Island package still reads cached frames by pathname"
VALID = declaration(SOURCE, "    private static func validFrames(")
assert "EagleIslandVerifiedFrameReader.readFrame(" in VALID
assert "Data(contentsOf: file" not in VALID and "file.resourceValues" not in VALID
assert VALID.index("EagleIslandVerifiedFrameReader.readFrame(") < VALID.index("UIImage(data: data)")
READER = declaration(SOURCE, MARKER)

CHECK = r'''
import Foundation
import Darwin

/* ACTUAL_READER */

@main enum Check {
    static func read(_ directory: URL) -> Data? {
        let descriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }
        return EagleIslandVerifiedFrameReader.readFrame(directoryFD: descriptor, index: 1)
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let original = root.appendingPathComponent("original", isDirectory: true)
        let moved = root.appendingPathComponent("moved", isDirectory: true)
        let outside = root.appendingPathComponent("outside")
        let frame = original.appendingPathComponent("frame01.png")
        let expected = Data("GOOD FRAME".utf8)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        try expected.write(to: frame)
        try Data("OUTSIDE".utf8).write(to: outside)
        precondition(read(original) == expected, "Regular frame rejected")

        let pinned = original.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        precondition(pinned >= 0)
        defer { _ = Darwin.close(pinned) }
        try FileManager.default.moveItem(at: original, to: moved)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        try Data(repeating: 0, count: 2 * 1024 * 1024 + 1).write(to: frame)
        precondition(EagleIslandVerifiedFrameReader.readFrame(directoryFD: pinned, index: 1) == expected,
                     "Pinned directory adopted a replacement pathname")
        precondition(read(original) == nil, "Oversized replacement accepted")

        try FileManager.default.removeItem(at: frame)
        try FileManager.default.createSymbolicLink(at: frame, withDestinationURL: outside)
        precondition(read(original) == nil, "Symlink accepted")
        try FileManager.default.removeItem(at: frame)
        try FileManager.default.linkItem(at: outside, to: frame)
        precondition(read(original) == nil, "Hardlink accepted")
        try FileManager.default.removeItem(at: frame)
        precondition(mkfifo(frame.path, 0o600) == 0)
        precondition(read(original) == nil, "FIFO accepted or blocked")
        precondition(EagleIslandVerifiedFrameReader.readFrame(directoryFD: pinned, index: 0) == nil)
        precondition(EagleIslandVerifiedFrameReader.readFrame(directoryFD: pinned, index: 18) == nil)
        print("PASS: pinned regular Island frame; replaced path, oversized, symlink, hardlink and FIFO rejected")
    }
}
'''.replace("/* ACTUAL_READER */", READER)

with tempfile.TemporaryDirectory(prefix="eagle-island-swift-fd-") as scratch:
    root = Path(scratch)
    source = root / "Check.swift"
    binary = root / "check"
    source.write_text(CHECK)
    subprocess.run([
        "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
        "-warnings-as-errors", "-parse-as-library", str(source), "-o", str(binary),
    ], check=True, cwd=ROOT, timeout=60)
    subprocess.run([str(binary), str(root)], check=True, cwd=ROOT, timeout=20)
