#!/usr/bin/env python3
"""Verify in-memory color edits and failures without system resources or native code."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation
nonisolated func entry(_ offset: Int) -> EagleSystemColorEntry {
    EagleSystemColorEntry(name: "test", coloroff: offset, ogb: 1, ogg: 2, ogr: 3, oga: 4,
                          b: 1, g: 2, r: 3, a: 4)
}
@main struct Tests {
    nonisolated static func main() throws {
        let original = Data([90, 91, 92, 93, 94, 95, 96, 97, 98, 99])
        let color = EagleSystemColorChannels(r: 10, g: 20, b: 30, a: 40)
        for offset in 0...6 {
            var entries = [entry(offset)]
            let patched = try EagleSystemColorPatch.prepare(original: original, entries: &entries, colors: [color])
            var expected = Array(original)
            expected.replaceSubrange(offset..<offset + 4, with: [30, 20, 10, 40])
            precondition(patched == Data(expected) && patched.count == original.count)
            precondition(entries[0].r == 10 && entries[0].ogr == 3 && entries[0].oga == 4)
        }
        var mismatch = [entry(0)]
        do {
            _ = try EagleSystemColorPatch.prepare(original: original, entries: &mismatch, colors: [])
            preconditionFailure("Count mismatch accepted")
        } catch EagleSystemColorPatchError.changedColorCount {
            precondition(mismatch[0].r == 3)
        }
        for offset in [-1, Int.min, 7, Int.max] {
            var entries = [entry(0), entry(offset)]
            do {
                _ = try EagleSystemColorPatch.prepare(original: original, entries: &entries, colors: [color, color])
                preconditionFailure("Invalid offset accepted")
            } catch EagleSystemColorPatchError.invalidOffset {
                precondition(entries.allSatisfy { $0.r == 10 && $0.ogr == 3 })
            }
        }
        for size in 0..<4 {
            var entries = [entry(0)]
            do {
                _ = try EagleSystemColorPatch.prepare(original: Data(repeating: 0, count: size), entries: &entries, colors: [color])
                preconditionFailure("Short data accepted")
            } catch EagleSystemColorPatchError.invalidOffset {}
        }
        var overlap = [entry(0), entry(0)]
        let later = EagleSystemColorChannels(r: 50, g: 60, b: 70, a: 80)
        let lastWins = try EagleSystemColorPatch.prepare(original: original, entries: &overlap, colors: [color, later])
        precondition(Array(lastWins.prefix(4)) == [70, 60, 50, 80])
        var empty: [EagleSystemColorEntry] = []
        let unchanged = try EagleSystemColorPatch.prepare(original: original, entries: &empty, colors: [])
        precondition(unchanged == original && original == Data([90, 91, 92, 93, 94, 95, 96, 97, 98, 99]))
        precondition(EagleSystemColorPatchError.changedColorCount.localizedDescription == "Color list changed. Reload before applying.")
        precondition(EagleSystemColorPatchError.invalidOffset.localizedDescription == "Color offset is no longer valid. Reload before applying.")
        print("PASS: BGRA, untouched bytes, original snapshot, bounds, short data, count mismatch, draft state, overlap order and errors")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-system-color-patch-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleCore/SystemColor/EagleSystemColorArchive.swift')),
        str(root / app_source_path('EagleCore/SystemColor/EagleSystemColorPatch.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
