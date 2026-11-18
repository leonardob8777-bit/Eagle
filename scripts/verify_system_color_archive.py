#!/usr/bin/env python3
"""Exercise the extracted CAR parser using synthetic bytes, without system files."""
from pathlib import Path
import struct
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
source_path = root / app_source_path('EagleCore/SystemColor/EagleSystemColorArchive.swift')
previous = subprocess.check_output([
    'git', 'show', 'e44079b:lara/views/tweaks/SystemColor.swift'
], cwd=root, text=True)
block = previous[previous.index('struct carcolorentry {'):previous.index('struct entry: Identifiable {')]
expected = block.replace('struct carcolorentry {', 'nonisolated struct EagleSystemColorEntry: Sendable {')
expected = expected.replace('enum carparser {', 'nonisolated enum EagleSystemColorArchive {')
expected = expected.replace('carcolorentry', 'EagleSystemColorEntry')
assert source_path.read_text().split('// Extracted from the inherited SystemColor editor; parsing semantics are preserved.\n', 1)[1] == expected.rstrip() + '\n'
print('PASS: extracted parser matches pre-cut algorithm and errors', flush=True)

swift = r'''
import Foundation
@main struct Tests {
    nonisolated static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let bytes = try Data(contentsOf: folder.appendingPathComponent("valid.car"))
        let colors = try EagleSystemColorArchive.parse(bytes)
        precondition(colors.count == 1)
        let color = colors[0]
        precondition(color.name == "Ink" && color.coloroff == 140)
        precondition([color.ogb, color.ogg, color.ogr, color.oga] == [17, 34, 51, 68])
        precondition([color.b, color.g, color.r, color.a] == [17, 34, 51, 68])
        var edited = color
        edited.r = 255
        precondition(edited.ogr == 51 && colors[0].r == 51)
        for length in 0..<bytes.count {
            do {
                _ = try EagleSystemColorArchive.parse(Data(bytes.prefix(length)))
                preconditionFailure("Truncated input accepted at \(length)")
            } catch {
                precondition((error as NSError).domain == "CAR")
            }
        }
        for code in [1, 2, 3, 4, 5, 6, 7, 99] {
            let invalid = try Data(contentsOf: folder.appendingPathComponent("invalid-\(code).car"))
            do {
                _ = try EagleSystemColorArchive.parse(invalid)
                preconditionFailure("Invalid fixture accepted: \(code)")
            } catch {
                precondition((error as NSError).domain == "CAR" && (error as NSError).code == code)
            }
        }
        let after = try Data(contentsOf: folder.appendingPathComponent("valid.car"))
        precondition(after == bytes)
        print("PASS: BGRA values, original preservation, 150 truncations and all 8 parser error codes")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-system-color-archive-') as directory:
    folder = Path(directory)
    data = bytearray(150)
    data[:8] = b'BOMStore'
    def u32(offset, value):
        struct.pack_into('>I', data, offset, value)
    u32(0x10, 32)
    u32(0x18, 80)
    u32(32, 4)
    for index, (offset, length) in enumerate([(100, 12), (112, 20), (132, 12), (144, 6)]):
        u32(36 + index * 8, offset)
        u32(40 + index * 8, length)
    u32(80, 1)
    u32(84, 0)
    data[88:95] = b'\x06COLORS'
    data[100:104] = b'tree'
    u32(108, 1)
    struct.pack_into('>HH', data, 112, 1, 1)
    u32(124, 2)
    u32(128, 3)
    data[140:144] = bytes([17, 34, 51, 68])
    data[144:150] = b'\x00Ink\x00\x00'
    (folder / 'valid.car').write_bytes(data)
    mutations = {
        1: (0, b'X'), 2: (89, b'X'), 3: (100, b'X'), 4: (112, b'\x00\x00'),
        5: (84, struct.pack('>I', 9)), 6: (108, struct.pack('>I', 9)),
        7: (124, struct.pack('>I', 9)), 99: (0x18, struct.pack('>I', 0xffffffff)),
    }
    for code, (offset, replacement) in mutations.items():
        invalid = bytearray(data)
        invalid[offset:offset + len(replacement)] = replacement
        (folder / f'invalid-{code}.car').write_bytes(invalid)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(source_path), str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
