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
var leaseAllowed = true
var nativeReady = true
var leaseBegins = 0
var leaseEnds = 0
var activeLeases = 0
func eagle_rc_lease_begin_operation() -> Bool {
    leaseBegins += 1
    guard leaseAllowed else { return false }
    activeLeases += 1
    return true
}
func eagle_rc_lease_end_operation() {
    require(activeLeases > 0, "Unbalanced native lease")
    activeLeases -= 1
    leaseEnds += 1
}
func ds_is_ready() -> Bool { nativeReady }
func apfs_own(_ path: UnsafePointer<CChar>, _ uid: uid_t, _ gid: gid_t) -> Int32 {
    require(activeLeases > 0, "APFS owner mutation escaped native lease")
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
require(leaseBegins == 1 && leaseEnds == 1 && activeLeases == 0, "Native success leaked lease")
nativeResult = -1
require(!access.changeOwner(path: path, uid: 501, gid: 502), "Native failure was accepted")
require(leaseBegins == 2 && leaseEnds == 2 && activeLeases == 0, "Native failure leaked lease")
let previousPath = nativePath
leaseAllowed = false
require(!access.changeOwner(path: "/busy/target", uid: 0, gid: 0), "Busy Prepare admitted owner write")
require(nativePath == previousPath && leaseBegins == 3 && leaseEnds == 2,
        "Busy Prepare reached APFS or released an unacquired lease")
leaseAllowed = true
nativeReady = false
require(!access.changeOwner(path: "/unprepared/target", uid: 0, gid: 0),
        "Unprepared DarkSword admitted owner write")
require(nativePath == previousPath && leaseBegins == 4 && leaseEnds == 3 && activeLeases == 0,
        "Unprepared DarkSword reached APFS or leaked lease")
require(!access.isAPFS(path: "/eagle-path-that-does-not-exist"), "Missing path reported as APFS")
print("PASS: APFS ownership adapter arguments, busy rejection and balanced native lease")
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
