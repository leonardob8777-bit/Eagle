#!/usr/bin/env python3
"""Verify bounded code-module identity in a local executable and loaded dylib."""

from pathlib import Path
import json
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
identity = ROOT / app_source_path("EagleCore/Diagnostics/EagleExecutableIdentity.swift")
snapshot = (ROOT / app_source_path("classes/EagleSupportSnapshot.swift")).read_text()
prepare = (ROOT / app_source_path("classes/EaglePrepareDiagnostics.swift")).read_text()
source = identity.read_text()
for report in [snapshot, prepare]:
    assert "Eagle module UUID (binary only): \\(EagleExecutableIdentity.currentUUID)" in report
    assert "Host executable UUID (binary only): \\(EagleExecutableIdentity.hostUUID)" in report
assert "class_getImageName(EagleExecutableImageMarker.self)" in source
assert "_dyld_get_image_header(0)" in source and "MH_EXECUTE" in source and "MH_DYLIB" in source
assert "Data(contentsOf:" not in source and "FileHandle" not in source
assert "maximumHeaderBytes = 256 * 1024" in source
assert "maximumImages = 4096" in source
assert "unsafeBitCast" not in source and "dlsym" not in source

fixture = r'''
import Foundation
import MachO
import EagleIdentityLocalLibraryFixture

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
header.filetype = UInt32(MH_DYLIB)
var validDylib = bytes(of: &header)
validDylib.append(bytes(of: &command))
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: validDylib) ==
    "01234567-89AB-CDEF-0123-456789ABCDEF")
header.filetype = UInt32(MH_BUNDLE)
var invalidType = bytes(of: &header)
invalidType.append(bytes(of: &command))
precondition(EagleExecutableIdentity.uuidString(fromMachOHeader: invalidType) == nil)
header.filetype = UInt32(MH_EXECUTE)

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
let host = EagleExecutableIdentity.hostUUID
precondition(current == host)
let library = localIdentityFixtureReport()
precondition(UUID(uuidString: library["module"] ?? "") != nil)
precondition(library["module"] != current && library["host"] == host)
let result: [String: Any] = ["executable": ["module": current, "host": host], "dylib": library]
print(String(data: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), encoding: .utf8)!)
'''

with tempfile.TemporaryDirectory(prefix="eagle-executable-identity-") as directory:
    work = Path(directory)
    fixture_path = work / "main.swift"
    library_fixture = work / "LibraryFixture.swift"
    library = work / "libEagleIdentityLocalLibraryFixture.dylib"
    binary = work / "identity"
    fixture_path.write_text(fixture)
    library_fixture.write_text('''import Foundation
public nonisolated func localIdentityFixtureReport() -> [String: String] {
    ["module": EagleExecutableIdentity.currentUUID, "host": EagleExecutableIdentity.hostUUID]
}
''')
    common = ["xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
              "-strict-concurrency=complete", "-warnings-as-errors"]
    subprocess.run(
        [*common, "-emit-library", "-emit-module", "-module-name", "EagleIdentityLocalLibraryFixture",
         str(identity), str(library_fixture), "-emit-module-path", str(work / "EagleIdentityLocalLibraryFixture.swiftmodule"),
         "-Xlinker", "-install_name", "-Xlinker", "@rpath/" + library.name,
         "-o", str(library)], check=True, timeout=60,
    )
    subprocess.run(
        [*common, "-module-name", "EagleIdentityLocalHostFixture",
         str(identity), str(fixture_path), "-I", str(work), "-L", str(work),
         "-lEagleIdentityLocalLibraryFixture", "-Xlinker", "-rpath", "-Xlinker", str(work), "-o", str(binary)],
        check=True,
        timeout=60,
    )
    observed = json.loads(subprocess.check_output([str(binary)], text=True, timeout=20))
    def linked_uuid(path):
        dwarf = subprocess.check_output(["xcrun", "dwarfdump", "--uuid", str(path)], text=True, timeout=20)
        expected = re.search(r"UUID: ([0-9A-F-]{36}) \(", dwarf)
        assert expected, dwarf
        return expected.group(1)
    executable_uuid = linked_uuid(binary)
    library_uuid = linked_uuid(library)
    assert library_uuid != executable_uuid
    assert observed["executable"] == {"module": executable_uuid, "host": executable_uuid}, observed
    assert observed["dylib"] == {"module": library_uuid, "host": executable_uuid}, observed
    print("Observed local fixture UUIDs: " + json.dumps(observed, sort_keys=True))

print("PASS: normal module/host UUIDs match executable; loaded dylib module matches its distinct linked UUID")
print("PASS: dylib preserves host UUID; all prior malformed-header cases plus dylib/bundle type checks pass")
