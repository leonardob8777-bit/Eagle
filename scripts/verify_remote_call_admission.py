#!/usr/bin/env python3
"""Verify distinct RemoteCall lifecycle gates without device execution."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-remote-admission-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

func state(_ file: Bool = false, _ remote: Bool = false,
           _ fresh: Bool = false, _ native: Bool = false,
           _ locked: Bool = false) -> EagleRemoteCallAdmission {
    EagleRemoteCallAdmission(
        fileOperationInProgress: file,
        remoteRunning: remote,
        freshSessionInFlight: fresh,
        nativeCallInFlight: native,
        safetyLocked: locked
    )
}

let idle = state()
require(idle.allowsPrepare && idle.allowsFreshSession && idle.allowsExclusiveCall && idle.allowsDestroy && idle.allowsPersistenceTransfer, "Idle state rejected")
let file = state(true)
require(file.allowsPrepare && !file.allowsFreshSession && !file.allowsExclusiveCall && file.allowsDestroy && !file.allowsPersistenceTransfer, "File gate changed")
let remote = state(false, true)
require(!remote.allowsPrepare && !remote.allowsFreshSession && !remote.allowsExclusiveCall && !remote.allowsDestroy && !remote.allowsPersistenceTransfer, "Remote-running gate changed")
let fresh = state(false, false, true)
require(!fresh.allowsPrepare && !fresh.allowsFreshSession && fresh.allowsExclusiveCall && !fresh.allowsDestroy && !fresh.allowsPersistenceTransfer, "Fresh-session gate changed")
let native = state(false, false, false, true)
require(!native.allowsPrepare && !native.allowsFreshSession && !native.allowsExclusiveCall && !native.allowsDestroy && !native.allowsPersistenceTransfer, "Native-call gate changed")
let locked = state(false, false, false, false, true)
require(!locked.allowsPrepare && locked.allowsFreshSession && !locked.allowsExclusiveCall && !locked.allowsDestroy && !locked.allowsPersistenceTransfer, "Safety-lock gate changed")
print("PASS: RemoteCall Prepare, fresh, exclusive, teardown and persistence gates")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
