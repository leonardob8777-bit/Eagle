#!/usr/bin/env python3
"""Verify passive, bounded identity of the currently loaded Eagle executable."""

from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
identity = ROOT / app_source_path("EagleCore/Diagnostics/EagleExecutableIdentity.swift")
snapshot = (ROOT / app_source_path("classes/EagleSupportSnapshot.swift")).read_text()
prepare = (ROOT / app_source_path("classes/EaglePrepareDiagnostics.swift")).read_text()
source = identity.read_text()
assert '"Executable UUID (binary only): \\(EagleExecutableIdentity.currentUUID)"' in snapshot
assert "Executable UUID (binary only): \\(EagleExecutableIdentity.currentUUID)" in prepare
assert "_dyld_get_image_header(0)" in source and "MH_EXECUTE" in source
assert "Data(contentsOf:" not in source and "FileHandle" not in source
assert "maximumHeaderBytes = 256 * 1024" in source

fixture = r'''
import Foundation
import MachO

func bytes<T>(of value: inout T) -> Data {
    withUnsafeBytes(of: &value) { Data($0) }
}

var header = mach_header_64()
header.magic = MH_MAGIC_64
header.filetype = UInt32(MH_EXECUTE)
header.ncmds = 1
header.sizeofcmds = UInt32(MemoryLayout<uuid_command>.size)
var command = uuid_command()
command.cmd = UInt32(LC_UUID)
command.cmdsize = UInt32(MemoryLayout<uuid_command>.size)
command.uuid = UUID(uuidString: "01234567-89AB-CDEF-0123-456789ABCDEF")!.uuid
var valid = bytes(of: &header)
valid.append(bytes(of: &command))
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: valid) ==
    "01234567-89AB-CDEF-0123-456789ABCDEF")

var noUUID = load_command()
noUUID.cmd = UInt32(LC_SEGMENT_64)
noUUID.cmdsize = UInt32(MemoryLayout<load_command>.size)
header.sizeofcmds = noUUID.cmdsize
var absent = bytes(of: &header)
absent.append(bytes(of: &noUUID))
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: absent) == nil)

header.ncmds = 2
header.sizeofcmds = command.cmdsize * 2
var duplicate = bytes(of: &header)
duplicate.append(bytes(of: &command))
duplicate.append(bytes(of: &command))
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: duplicate) == nil)

header.ncmds = 1
header.sizeofcmds = command.cmdsize
command.uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!.uuid
var emptyIdentity = bytes(of: &header)
emptyIdentity.append(bytes(of: &command))
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: emptyIdentity) == nil)

var badMagic = valid
badMagic[0] = 0
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: badMagic) == nil)
var truncated = valid
truncated.removeLast()
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: truncated) == nil)
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: Data()) == nil)

let current = EagleExecutableIdentity.currentUUID
precondition(UUID(uuidString: current) != nil)
print(current)
'''

with tempfile.TemporaryDirectory(prefix="eagle-executable-identity-") as directory:
    fixture_path = Path(directory) / "main.swift"
    binary = Path(directory) / "identity"
    fixture_path.write_text(fixture)
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            str(identity), str(fixture_path), "-o", str(binary),
        ],
        check=True,
        timeout=60,
    )
    observed = subprocess.check_output([str(binary)], text=True, timeout=20).strip()
    dwarf = subprocess.check_output(["xcrun", "dwarfdump", "--uuid", str(binary)],
                                    text=True, timeout=20)
    expected = re.search(r"UUID: ([0-9A-F-]{36}) \(", dwarf)
    assert expected, dwarf
    assert observed == expected.group(1), (observed, expected.group(1))

print("PASS: passive executable LC_UUID matches linked binary; malformed headers fail cleanly")
