#!/usr/bin/env python3
"""Verify Eagle's passcode local/VFS file access boundary."""

from pathlib import Path
from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("EagleServices/Passcode/EaglePasscodeThemeManager.swift")).read_text()
require_no_manager_dependency(manager)
assert manager.count("fileAccess.read(") >= 5, "Passcode backup, apply or restore bypassed the read boundary"
assert "private func readTarget(" in manager and manager.count("readTarget(") >= 6, (
    "Passcode apply/restore stopped using the checked read wrapper"
)
assert "private func writeTarget(" in manager and manager.count("writeTarget(") >= 5, (
    "Passcode apply/restore/rollback stopped using the checked write wrapper"
)
assert "fileAccess.readBound" in manager and "fileAccess.writeBound" in manager
assert manager.count("fileAccess.write(") >= 2, "DarkSword's nonempty file boundary was lost"
with tempfile.TemporaryDirectory(prefix="eagle-passcode-access-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var fallback = Data("fallback".utf8)
    var reportedSize: Int64?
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
    func vfssize(path: String) -> Int64 { reportedSize ?? Int64(fallback.count) }

    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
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
require(EagleAccessManager.shared.readPath == nil, "VFS fallback ran for a local file")
require(access.read(missingPath, 4096) == EagleAccessManager.shared.fallback, "VFS fallback result changed")
require(EagleAccessManager.shared.readPath == missingPath && EagleAccessManager.shared.readMaximum == 4096,
        "VFS fallback arguments changed")
require(access.read(localPath, local.count - 1) == nil, "Oversized local file was accepted")
require(access.read(missingPath, 0) == nil, "Zero read limit was accepted")
EagleAccessManager.shared.reportedSize = Int64(EagleAccessManager.shared.fallback.count + 2)
require(access.read(missingPath, 4096) == nil, "Truncated VFS result was accepted")
EagleAccessManager.shared.reportedSize = nil
require(access.read(missingPath, 3) == nil, "Oversized VFS file was accepted")
let payload = Data([1, 2, 3])
require(access.write(missingPath, payload) == EaglePasscodeWriteResult(ok: true, message: "written"),
        "Successful write result changed")
require(EagleAccessManager.shared.writePath == missingPath && EagleAccessManager.shared.writeData == payload,
        "Write arguments changed")
EagleAccessManager.shared.writeResult = (false, "denied")
require(access.write(missingPath, payload) == EaglePasscodeWriteResult(ok: false, message: "denied"),
        "Failed write result changed")
let cache = "/private/var/mobile/Library/Caches/TelephonyUI-16"
require(EaglePasscodeAlternatePath.cacheRoot("/var/mobile/Library/Caches/TelephonyUI-16") == cache,
        "The /var alias did not normalize to the exact cache")
require(EaglePasscodeAlternatePath.digitPath("/var/mobile/Library/Caches/TelephonyUI-16/0.png",
                                            cacheRoot: cache) == cache + "/0.png",
        "An exact digit under the verified cache was rejected")
for rejected in [
    "/private/var/mobile/Library/Caches/TelephonyUI-15/0.png",
    cache + "/../TelephonyUI-15/0.png",
    cache + "//0.png",
    cache + "/other.txt",
    cache + "/a/b/c/d/e/f/g/0.png"
] {
    require(EaglePasscodeAlternatePath.digitPath(rejected, cacheRoot: cache) == nil,
            "A foreign or malformed digit path was accepted: \(rejected)")
}
require(EaglePasscodeAlternatePath.cacheRoot(cache + "/extra") == nil,
        "A nested directory was accepted as the cache root")
print("PASS: passcode local read, VFS fallback and write result boundary")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleServices/Passcode/EaglePasscodeFileAccess.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run(
        [str(binary), str(work / "local.bin"), str(work / "missing.bin")],
        check=True,
    )
