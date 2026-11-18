#!/usr/bin/env python3
"""Check the extracted passcode image discovery against the previous screen."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen_path = "lara/views/tweaks/passcode/PasscodeView.swift"
old = subprocess.check_output(["git", "show", f"f042650:{screen_path}"], cwd=root, text=True)
start = old.index("    struct ZipEntry {")
end = old.index("    func applyTheme() {", start)
removed = old[start:end]
assert "readLocalFileEntry(" in removed and "func decompress(" in removed
expected = old.replace("import Compression\n", "").replace(
    "findAndExtractImages(from: tempDir)",
    "EaglePasscodeImportedImages.extract(from: tempDir)",
)
expected = expected[:expected.index("    struct ZipEntry {")] + expected[expected.index("    func applyTheme() {"):]
assert expected == subprocess.check_output(
    ["git", "show", f"c24e634:{screen_path}"], cwd=root, text=True
)

old_method = removed[removed.index("    func findAndExtractImages("):removed.index("    func matchFilenameToKey(")]
expected_method = old_method.replace(
    "func findAndExtractImages(from directory: URL)",
    "static func extract(from directory: URL)",
).replace("matchFilenameToKey(", "EaglePasscodeDigitFilename.digit(in: ")
core = (root / app_source_path("EagleCore/Passcode/EaglePasscodeImportedImages.swift")).read_text()
assert "\n".join(line.rstrip() for line in expected_method.splitlines()).rstrip() in core

runner = r'''
import Foundation

@main struct Checks {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        func put(_ name: String, _ text: String) throws {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try put("theme/0.png", "zero")
        try put("theme/1.JPG", "one")
        try put("theme/2.jpeg", "two")
        try put("theme/other-2-3--dark.png", "three")
        try put("theme/note.txt", "ignored")
        try put("theme/.hidden/4.png", "hidden")
        try put("theme/._5.png", "metadata")
        let images = try EaglePasscodeImportedImages.extract(from: root)
        precondition(images.count == 4, "Unexpected imported digits: \(images.keys)")
        for (digit, value) in [("0", "zero"), ("1", "one"), ("2", "two"), ("3", "three")] {
            precondition(images[digit] == Data(value.utf8), digit)
        }
        print("PASS: four imported digits, Telephony name, mixed extensions and hidden files")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-import-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(runner)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeImportedImages.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(work / "theme-root")], check=True, timeout=20)
print("PASS: screen source and extracted image discovery match f042650")
