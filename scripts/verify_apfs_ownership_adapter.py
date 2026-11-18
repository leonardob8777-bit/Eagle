#!/usr/bin/env python3
"""Check APFS adapter return codes and exact native ownership arguments."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-apfs-owner-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Darwin
import Foundation

var nativeResult: Int32 = 0
var nativePath = ""
var nativeUID: uid_t = 0
var nativeGID: gid_t = 0
func apfs_own(_ path: UnsafePointer<CChar>, _ uid: uid_t, _ gid: gid_t) -> Int32 {
    nativePath = String(cString: path)
    nativeUID = uid
    nativeGID = gid
    return nativeResult
}

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let access: any EagleAPFSOwnershipAccess = EagleDarkSwordAPFSOwnership()
let path = "/temporary/target"
require(access.changeOwner(path: path, uid: 501, gid: 502), "Native success was rejected")
require(nativePath == path && nativeUID == 501 && nativeGID == 502, "Ownership arguments changed")
nativeResult = -1
require(!access.changeOwner(path: path, uid: 501, gid: 502), "Native failure was accepted")
require(!access.isAPFS(path: "/eagle-path-that-does-not-exist"), "Missing path reported as APFS")
print("PASS: APFS ownership adapter argument and failure handling")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleCore/Access/EagleAPFSOwnershipAccess.swift")),
            str(root / app_source_path("EagleAdapters/Access/EagleDarkSwordAPFSOwnership.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
