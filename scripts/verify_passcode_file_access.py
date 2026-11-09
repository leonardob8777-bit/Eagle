#!/usr/bin/env python3
"""Verify Eagle's passcode local/VFS file access boundary."""

from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
view = (root / "lara/views/tweaks/passcode/PasscodeView.swift").read_text()
manager = view[view.index("final class PasscodeThemeManager:"):view.index("\nstruct PasscodeView:")]
assert "laramgr" not in manager, "Passcode theme logic regained the inherited manager"
assert manager.count("fileAccess.read(") == 3, "Passcode read boundary changed"
assert manager.count("fileAccess.write(") == 3, "Passcode write/rollback boundary changed"
with tempfile.TemporaryDirectory(prefix="eagle-passcode-access-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

final class laramgr {
    static let shared = laramgr()
    var fallback = Data("fallback".utf8)
    var readPath: String?
    var readMaximum = 0
    var writePath: String?
    var writeData: Data?
    var writeResult = (ok: true, message: "written")

    func vfsread(path: String, maxSize: Int) -> Data? {
        readPath = path
        readMaximum = maxSize
        return fallback
    }

    func lara_overwritefile(target: String, data: Data) -> (ok: Bool, message: String) {
        writePath = target
        writeData = data
        return writeResult
    }
}

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let localPath = CommandLine.arguments[1]
let missingPath = CommandLine.arguments[2]
let local = Data("local".utf8)
try! local.write(to: URL(fileURLWithPath: localPath))
let access = EaglePasscodeFileAccess.live
require(access.read(localPath, 27) == local, "Readable local file did not win")
require(laramgr.shared.readPath == nil, "VFS fallback ran for a local file")
require(access.read(missingPath, 4096) == laramgr.shared.fallback, "VFS fallback result changed")
require(laramgr.shared.readPath == missingPath && laramgr.shared.readMaximum == 4096,
        "VFS fallback arguments changed")
let payload = Data([1, 2, 3])
require(access.write(missingPath, payload) == EaglePasscodeWriteResult(ok: true, message: "written"),
        "Successful write result changed")
require(laramgr.shared.writePath == missingPath && laramgr.shared.writeData == payload,
        "Write arguments changed")
laramgr.shared.writeResult = (false, "denied")
require(access.write(missingPath, payload) == EaglePasscodeWriteResult(ok: false, message: "denied"),
        "Failed write result changed")
print("PASS: passcode local read, VFS fallback and write result boundary")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / "lara/EagleServices/Passcode/EaglePasscodeFileAccess.swift"),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run(
        [str(binary), str(work / "local.bin"), str(work / "missing.bin")],
        check=True,
    )
