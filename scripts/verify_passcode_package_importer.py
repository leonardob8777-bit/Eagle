#!/usr/bin/env python3
"""Exercise the passcode package importer using disposable ZIP themes."""
from pathlib import Path
import io
import struct
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen_path = app_source_path("views/tweaks/passcode/PasscodeView.swift")
screen = (root / screen_path).read_text()
file_picker = screen.split("        .fileImporter(", 1)[1].split("        .task {", 1)[0]
assert 'UTType(filenameExtension: "passthm") ?? .zip, .zip' in file_picker
assert "allowsMultipleSelection: false" in file_picker
assert "handleFileImport(result)" in file_picker

handler = screen.split("    func handleFileImport(", 1)[1].split("    func importPassthmFile(", 1)[0]
assert "case .success(let urls):" in handler and "guard let url = urls.first else { return }" in handler
assert "importPassthmFile(url: url)" in handler
assert "case .failure(let error):" in handler and "showStatus(failureMessage(error), failed: true, keepVisible: true)" in handler

importer = screen.split("    func importPassthmFile(", 1)[1].split("    func applyTheme()", 1)[0]
assert "guard !processing && !passcodeThemeManager.isApplying else { return }" in importer
assert "styleLoadID = UUID()" in importer
assert "let extractedKeys = try EaglePasscodePackageImporter.importImages(from: url)" in importer
assert importer.index("importImages(from: url)") < importer.index("DispatchQueue.main.async {\n                    for (keyId, imageData) in extractedKeys")
assert "selectedKeys[keyId] = imageData" in importer
assert "if !extractedKeys.isEmpty { loadedStyleName = name }" in importer
assert importer.count("processing = false") == 2  # Success and failure both release the screen.
assert "showStatus(failureMessage(error), failed: true, keepVisible: true)" in importer
assert "startAccessingSecurityScopedResource" not in screen
assert "EaglePasscodeImportedImages.extract" not in screen

runner = r'''
import Foundation

nonisolated enum EagleAppDiagnostics {
    static let log: @Sendable (String) -> Void = { _ in }
}

@main struct Checks {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let scratch = root.appendingPathComponent("scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        for name in ["stored.passthm", "deflated.passthm"] {
            let images = try EaglePasscodePackageImporter.importImages(
                from: root.appendingPathComponent(name), temporaryDirectory: scratch
            )
            precondition(images.count == 2)
            precondition(images["0"] == Data("zero".utf8))
            precondition(images["1"] == Data("one".utf8))
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
            precondition(leftovers.isEmpty)
        }
        for name in ["invalid.passthm", "corrupt.passthm"] {
            do {
                _ = try EaglePasscodePackageImporter.importImages(
                    from: root.appendingPathComponent(name), temporaryDirectory: scratch
                )
                preconditionFailure("Invalid ZIP was accepted: " + name)
            } catch {
                let leftovers = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
                precondition(leftovers.isEmpty)
            }
        }
        print("PASS: stored/deflated passcode imports, invalid package and temporary cleanup")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-package-") as directory:
    work = Path(directory)
    for method, name in [(zipfile.ZIP_STORED, "stored"), (zipfile.ZIP_DEFLATED, "deflated")]:
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=method) as archive:
            archive.writestr("digits/0.png", b"zero")
            archive.writestr("digits/1.JPG", b"one")
            archive.writestr("digits/._2.png", b"metadata")
        (work / f"{name}.passthm").write_bytes(buffer.getvalue())
    (work / "invalid.passthm").write_bytes(b"not a ZIP")
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("0.png", b"bad")
        archive.writestr("1.png", b"good")
    corrupt = bytearray(buffer.getvalue())
    central = corrupt.index(b"PK\x01\x02")
    struct.pack_into("<I", corrupt, central + 16, 0)
    (work / "corrupt.passthm").write_bytes(corrupt)
    source = work / "Checks.swift"
    source.write_text(runner)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")),
        str(root / app_source_path("EagleCore/Archives/EagleThemeArchiveExtractor.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeImportedImages.swift")),
        str(root / app_source_path("EagleServices/Passcode/EaglePasscodePackageImporter.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(work)], check=True, timeout=20)
print("PASS: screen delegates package import, reports errors and releases busy state")
