#!/usr/bin/env python3
"""Check Eagle plist edits, preservation and failure messages on temporary files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen = (root / app_source_path("views/tweaks/mobilegestalt/GestaltView.swift")).read_text()
wrapper = screen.split("func verifyPlist(", 1)[1]
assert "EaglePropertyListService.validatedOverwriteData(plist, targetPath: targetPath)" in wrapper
assert "catch let issue as EaglePropertyListService.WriteValidationIssue" in wrapper
assert "title: issue.title" in wrapper and "body: issue.body" in wrapper
assert "throw issue.message" in wrapper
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

let oversized = root.appendingPathComponent("oversized.plist")
FileManager.default.createFile(atPath: oversized.path, contents: nil)
let oversizedHandle = try FileHandle(forWritingTo: oversized)
try oversizedHandle.truncate(atOffset: UInt64(EaglePropertyListService.maximumDocumentBytes + 1))
try oversizedHandle.close()
require(EaglePropertyListService.get(path: oversized.path, key: "anything").message.contains("exceeds 16 MiB"),
        "Oversized plist was read before admission")
var oversizedWrites = 0
let oversizedSet = EaglePropertyListService.set(path: oversized.path, key: ("new", "value")) { _, _ in
    oversizedWrites += 1
    return (true, "unexpected")
}
require(!oversizedSet.ok && oversizedWrites == 0, "Oversized plist reached the writer")
let oversizedSize = (try FileManager.default.attributesOfItem(atPath: oversized.path)[.size] as? NSNumber)?.intValue
require(oversizedSize == EaglePropertyListService.maximumDocumentBytes + 1,
        "Rejected plist changed on disk")

let linked = root.appendingPathComponent("linked.plist")
try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)
require(EaglePropertyListService.get(path: linked.path, key: "keep").value as? String == "original",
        "Existing symlink-to-regular-file reads changed")

let originalTargetBytes = try Data(contentsOf: target)
let validated = try EaglePropertyListService.validatedOverwriteData(initial, targetPath: target.path)
require(validated.starts(with: Data("bplist".utf8)), "Validated overwrite must produce a binary plist")
let afterValidation = try Data(contentsOf: target)
require(afterValidation == originalTargetBytes, "Validation must not write target")
_ = try EaglePropertyListService.validatedOverwriteData(initial, targetPath: root.appendingPathComponent("absent.plist").path)

let issueCases: [(EaglePropertyListService.WriteValidationIssue, String, String, String)] = [
    (.emptyTarget, "Dangerous Plist State Detected", "The current plist file is already 0 bytes. Overwriting has been aborted to prevent corruption.", "Current MobileGestalt file is 0 bytes."),
    (.invalidStructure, "Invalid Property List", "The plist is invalid and cannot be written safely.", "Invalid plist structure."),
    (.emptySerializedData, "Refusing Empty Plist Write", "The generated plist would become 0 bytes after overwrite. Operation cancelled.", "Serialized plist data is empty."),
    (.invalidSerializedData, "Invalid Serialized Property List", "The generated plist failed validation after serialization.", "Serialized plist validation failed."),
    (.oversizedSerializedData, "Property List Too Large", "The generated plist exceeds 16 MiB. No changes were made.", "Serialized plist exceeds 16 MiB."),
]
for (issue, title, body, message) in issueCases {
    require(issue.title == title && issue.body == body && issue.message == message, "Validation alert or error text changed")
}
let emptyTarget = root.appendingPathComponent("zero.plist")
try Data().write(to: emptyTarget)
do {
    _ = try EaglePropertyListService.validatedOverwriteData(["bad": URL(fileURLWithPath: "/tmp")], targetPath: emptyTarget.path)
    fatalError("Zero-byte target accepted")
} catch let issue as EaglePropertyListService.WriteValidationIssue {
    require(issue == .emptyTarget, "Zero-byte target must be checked before plist structure")
}
do {
    _ = try EaglePropertyListService.validatedOverwriteData(["bad": URL(fileURLWithPath: "/tmp")], targetPath: target.path)
    fatalError("Invalid plist accepted")
} catch let issue as EaglePropertyListService.WriteValidationIssue {
    require(issue == .invalidStructure, "Invalid structure error changed")
}
let afterRejection = try Data(contentsOf: target)
require(afterRejection == originalTargetBytes, "Rejected validation must not write target")
let hugeValue = Data(repeating: 0x4f, count: EaglePropertyListService.maximumDocumentBytes)
var hugeWrites = 0
let hugeSet = EaglePropertyListService.set(path: target.path, key: ("huge", hugeValue)) { _, _ in
    hugeWrites += 1
    return (true, "unexpected")
}
require(!hugeSet.ok && hugeWrites == 0, "Oversized serialized plist reached the writer")
do {
    _ = try EaglePropertyListService.validatedOverwriteData(["huge": hugeValue], targetPath: target.path)
    fatalError("Oversized serialized document was accepted")
} catch let issue as EaglePropertyListService.WriteValidationIssue {
    require(issue == .oversizedSerializedData, "Oversized document returned the wrong issue")
}
let afterOversizedOutput = try Data(contentsOf: target)
require(afterOversizedOutput == originalTargetBytes, "Oversized output changed the target")
print("PASS: plist preservation, binary format, force, removal, failed writes and pre-write validation/alerts")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleServices/Preferences/EaglePropertyListService.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary), str(work)], check=True)
