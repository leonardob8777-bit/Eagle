#!/usr/bin/env python3
"""Exercise Eagle's sandbox writer against disposable local files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-sandbox-writer-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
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
print("PASS: sandbox writer overwrite, truncate and failure readback")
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
