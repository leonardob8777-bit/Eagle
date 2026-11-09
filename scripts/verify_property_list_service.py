#!/usr/bin/env python3
"""Check Eagle plist edits, preservation and failure messages on temporary files."""

from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-plist-service-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let target = root.appendingPathComponent("settings.plist")
let initial: [String: Any] = ["keep": "original", "change": "before"]
try PropertyListSerialization.data(fromPropertyList: initial, format: .binary, options: 0)
    .write(to: target)

let writer: (String, Data) -> (ok: Bool, message: String) = { path, data in
    do {
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        return (true, "ok")
    } catch {
        return (false, error.localizedDescription)
    }
}

let changed = EaglePropertyListService.set(
    path: target.path, key: ("change", "after"), overwrite: writer
)
require(changed.ok && changed.message == "overwrote plist at path \(target.path)", "Set message changed")
require(EaglePropertyListService.get(path: target.path, key: "keep").value as? String == "original", "Unrelated key lost")
require(EaglePropertyListService.get(path: target.path, key: "change").value as? String == "after", "Updated key differs")
var format = PropertyListSerialization.PropertyListFormat.xml
let binary = try Data(contentsOf: target)
_ = try PropertyListSerialization.propertyList(from: binary, options: [], format: &format)
require(format == .binary, "Binary plist format changed")

let removed = EaglePropertyListService.set(path: target.path, key: ("change", nil), overwrite: writer)
require(removed.ok, "Remove failed")
require(EaglePropertyListService.get(path: target.path, key: "change").message == "key change not found", "Removed key remains")
require(EaglePropertyListService.get(path: target.path, key: "keep").value as? String == "original", "Remove changed unrelated key")

let missing = root.appendingPathComponent("new.plist")
require(!EaglePropertyListService.set(path: missing.path, key: ("new", "value"), overwrite: writer).ok, "Missing file was created without force")
require(!FileManager.default.fileExists(atPath: missing.path), "Missing file appeared")
require(EaglePropertyListService.set(path: missing.path, key: ("new", "value"), force: true, overwrite: writer).ok, "Forced creation failed")
require(EaglePropertyListService.get(path: missing.path, key: "new").value as? String == "value", "Forced creation readback differs")

let rejected = EaglePropertyListService.set(path: target.path, key: ("keep", "changed")) { _, _ in
    (false, "denied")
}
require(rejected.message == "overwrite failed: denied", "Writer failure message changed")
require(EaglePropertyListService.get(path: target.path, key: "keep").value as? String == "original", "Rejected write changed file")

let invalid = root.appendingPathComponent("array.plist")
try PropertyListSerialization.data(fromPropertyList: ["array"], format: .binary, options: 0)
    .write(to: invalid)
require(EaglePropertyListService.get(path: invalid.path, key: "anything").message.contains("Property list root is not a dictionary."), "Invalid root message changed")
print("PASS: plist preservation, binary format, force, removal and failed writes")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / "lara/EagleServices/Preferences/EaglePropertyListService.swift"),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary), str(work)], check=True)
