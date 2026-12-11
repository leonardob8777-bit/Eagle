#!/usr/bin/env python3
"""Exercise the passcode package importer using disposable ZIP themes."""
from pathlib import Path
import io
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner

root = Path(__file__).resolve().parents[1]
screen_path = app_source_path("views/tweaks/passcode/PasscodeView.swift")
old = subprocess.check_output(
    ["git", "show", "5548d0d:lara/views/tweaks/passcode/PasscodeView.swift"], cwd=root, text=True,
)
start = old.index("            let accessing = url.startAccessingSecurityScopedResource()")
end = old.index("                DispatchQueue.main.async {\n                    for (keyId, imageData) in extractedKeys", start)
assert "url.stopAccessingSecurityScopedResource()" in old[start:end]
assert 'tempDir.appendingPathComponent("theme.zip")' in old[start:end]
assert "EaglePasscodeImportedImages.extract(from: tempDir)" in old[start:end]
expected = old[:start] + '''            do {
                let extractedKeys = try EaglePasscodePackageImporter.importImages(from: url)

''' + old[end:]
expected = expected.replace("PasscodeGalleryManager", "EaglePasscodeGalleryStore")
# Visual-only polish on this screen (spinner and Dynamic Island in the preview);
# the importer contract above is unchanged.
for before, after in (
    ("                    if styleGallery.isLoading {\n"
     "                        ProgressView()\n",
     "                    if styleGallery.isLoading {\n"
     "                        EagleMarkSpinner(size: 18, color: .secondary)\n"),
    ("                            .padding(.bottom, proxy.size.height * 0.05)\n"
     "                            .accessibilityHidden(true)\n"
     "                        }\n",
     "                            .padding(.bottom, proxy.size.height * 0.05)\n"
     "                            .accessibilityHidden(true)\n"
     "                        }\n"
     "\n"
     "                        // The Dynamic Island, so the preview reads as a real iPhone.\n"
     "                        Capsule(style: .continuous)\n"
     "                            .fill(Color.black)\n"
     "                            .frame(width: width * 0.31, height: width * 0.09)\n"
     "                            .frame(maxHeight: .infinity, alignment: .top)\n"
     "                            .padding(.top, width * 0.035)\n"
     "                            .accessibilityHidden(true)\n"),
):
    assert expected.count(before) == 1, before
    expected = expected.replace(before, after)
assert expected == project_previous_project_banner((root / screen_path).read_text())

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
        do {
            _ = try EaglePasscodePackageImporter.importImages(
                from: root.appendingPathComponent("invalid.passthm"), temporaryDirectory: scratch
            )
            preconditionFailure("Invalid ZIP was accepted")
        } catch {
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
            precondition(leftovers.isEmpty)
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
print("PASS: screen import changed only at package-service call")
