#!/usr/bin/env python3
"""Exercise Eagle's sandbox writer against disposable local files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-sandbox-writer-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Darwin
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let target = root.appendingPathComponent("existing.plist")
try Data("old content".utf8).write(to: target)
let writer: any EagleSandboxFileAccess = EagleSandboxFileWriter()

let replacement = Data("new content".utf8)
let first = writer.overwrite(path: target.path, data: replacement)
require(first.ok && first.message == "ok (11 bytes)", "Existing file overwrite failed")
let readback = try Data(contentsOf: target)
require(readback == replacement, "Overwrite readback differs")

let empty = writer.overwrite(path: target.path, data: Data())
require(empty.ok && empty.message == "ok (0 bytes)", "Empty overwrite failed")
let truncated = try Data(contentsOf: target)
require(truncated.isEmpty, "Empty overwrite did not truncate")

let missingParent = root.appendingPathComponent("missing/other.plist")
let failed = writer.overwrite(path: missingParent.path, data: replacement)
require(!failed.ok && failed.message.contains("sbx open failed"), "Missing parent must fail")
require(!FileManager.default.fileExists(atPath: missingParent.path), "Failed write created a file")

let victim = root.appendingPathComponent("victim")
try Data("KEEP ME".utf8).write(to: victim)
let linked = root.appendingPathComponent("linked")
try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: victim)
let hardlinked = root.appendingPathComponent("hardlinked")
try FileManager.default.linkItem(at: victim, to: hardlinked)
let directory = root.appendingPathComponent("directory")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
let fifo = root.appendingPathComponent("fifo")
require(fifo.path.withCString { Darwin.mkfifo($0, 0o600) } == 0, "FIFO setup failed")
for unsafe in [linked, hardlinked, directory, fifo] {
    let result = writer.overwrite(path: unsafe.path, data: replacement)
    require(!result.ok && EagleSandboxFileWriter.isUnsafeTargetFailure(result),
            "Unsafe sandbox target was accepted")
}
let victimAfter = try Data(contentsOf: victim)
require(victimAfter == Data("KEEP ME".utf8), "A linked target was changed")
print("PASS: sandbox writer overwrite, truncate, safe failures and linked/special target rejection")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleCore/Access/EagleSandboxFileAccess.swift")),
            str(root / app_source_path("EagleAdapters/Access/EagleSandboxFileWriter.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary), str(work)], check=True)

    manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
    source_method = declaration(manager, "    func overwriteFile(target: String, source: String,")
    data_method = declaration(manager, "    func overwriteFile(target: String, data: Data,")
    assert source_method.count("EagleSandboxFileWriter.isUnsafeTargetFailure(result)") == 1
    assert data_method.count("EagleSandboxFileWriter.isUnsafeTargetFailure(result)") == 1
    fallback = work / "Fallback.swift"
    fallback.write_text(r'''
import Darwin
import Foundation

final class EagleAccessManager {
    var sbxready = true
    var vfsready = true
    let sandboxFileAccess: any EagleSandboxFileAccess = EagleSandboxFileWriter()
    var vfsCalls = 0
    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        vfsCalls += 1
        return true
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        vfsCalls += 1
        return true
    }
''' + source_method + "\n" + data_method + r'''
}

@main struct FallbackChecks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let manager = EagleAccessManager()
        let payload = Data("NEW".utf8)
        let source = root.appendingPathComponent("source")
        try payload.write(to: source)
        let victim = root.appendingPathComponent("fallback-victim")
        try Data("KEEP".utf8).write(to: victim)
        let linked = root.appendingPathComponent("fallback-link")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: victim)
        let direct = manager.overwriteFile(target: linked.path, data: payload)
        precondition(!direct.ok && direct.message.hasPrefix("unsafe target:") && manager.vfsCalls == 0,
                     "Unsafe Data target reached VFS fallback")
        let fromSource = manager.overwriteFile(target: linked.path, source: source.path)
        precondition(!fromSource.ok && fromSource.message.hasPrefix("unsafe target:") && manager.vfsCalls == 0,
                     "Unsafe source target reached VFS fallback")
        let victimAfter = try Data(contentsOf: victim)
        precondition(victimAfter == Data("KEEP".utf8),
                     "Unsafe fallback changed the victim")
        let hardlinked = root.appendingPathComponent("fallback-hardlink")
        try FileManager.default.linkItem(at: victim, to: hardlinked)
        let directory = root.appendingPathComponent("fallback-directory")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let fifo = root.appendingPathComponent("fallback-fifo")
        precondition(fifo.path.withCString { Darwin.mkfifo($0, 0o600) } == 0)
        manager.sbxready = false
        for unsafe in [linked, hardlinked, directory, fifo] {
            let dataResult = manager.overwriteFile(target: unsafe.path, data: payload)
            let sourceResult = manager.overwriteFile(target: unsafe.path, source: source.path)
            precondition(!dataResult.ok && !sourceResult.ok &&
                         dataResult.message.hasPrefix("unsafe target:") &&
                         sourceResult.message.hasPrefix("unsafe target:") && manager.vfsCalls == 0,
                         "VFS-only path accepted a visible unsafe target")
        }
        let normal = root.appendingPathComponent("fallback-normal")
        try Data("OLD".utf8).write(to: normal)
        precondition(manager.overwriteFile(target: normal.path, data: payload).ok &&
                     manager.overwriteFile(target: normal.path, source: source.path).ok,
                     "VFS-only normal target lost fallback")
        precondition(manager.vfsCalls == 2, "Expected two VFS-only normal calls")
        let inaccessible = root.appendingPathComponent("missing-parent/target")
        precondition(manager.overwriteFile(target: inaccessible.path, data: payload).ok,
                     "VFS-only unseen target lost fallback")
        precondition(manager.overwriteFile(target: inaccessible.path, source: source.path).ok,
                     "VFS-only unseen source target lost fallback")
        manager.sbxready = true
        precondition(manager.overwriteFile(target: inaccessible.path, data: payload).ok &&
                     manager.overwriteFile(target: inaccessible.path, source: source.path).ok,
                     "Ordinary sandbox open failure lost VFS fallback")
        precondition(manager.vfsCalls == 6, "Expected normal VFS fallbacks from both entry routes")
        print("PASS: both manager overloads block unsafe local/VFS-only targets and retain normal fallback")
    }
}
''')
    fallback_binary = work / "verify-fallback"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
        str(root / app_source_path("EagleCore/Access/EagleSandboxFileAccess.swift")),
        str(root / app_source_path("EagleAdapters/Access/EagleSandboxFileWriter.swift")),
        str(fallback), "-o", str(fallback_binary),
    ], check=True)
    subprocess.run([str(fallback_binary), str(work)], check=True)
