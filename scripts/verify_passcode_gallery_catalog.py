#!/usr/bin/env python3
"""Exercise real passcode catalog admission rules without a network client."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation

@main struct Checks {
    nonisolated static func main() throws {
        let base = URL(string: "https://example.test/catalogs/")!
        let digest = String(repeating: "a", count: 64)
        let theme: [String: Any] = [
            "id": "digit-one", "name": "Digit one", "preview": "preview.png",
            "url": "theme.passthm", "sha256": digest, "byteCount": 123
        ]
        func decode(_ items: [[String: Any]], schema: Int = 1) throws -> PasscodeRepoData {
            let catalog: [String: Any] = ["schemaVersion": schema, "repo_name": "Fixture", "themes": items]
            return try EaglePasscodeGalleryCatalog.decode(
                JSONSerialization.data(withJSONObject: catalog), baseURL: base
            )
        }
        func rejected(_ items: [[String: Any]], schema: Int = 1) throws {
            do { _ = try decode(items, schema: schema); preconditionFailure("Invalid catalog accepted") }
            catch { precondition((error as NSError).code == CocoaError.fileReadCorruptFile.rawValue) }
        }
        let valid = try decode([theme])
        precondition(valid.name == "Fixture" && valid.themes.count == 1)
        precondition(valid.themes[0].canInstall && valid.baseURL == base)
        try rejected([theme], schema: 2)
        try rejected([theme, theme])
        for (field, value) in [
            ("id", "BAD ID"), ("preview", "http://example.test/preview.png"),
            ("sha256", "bad"), ("url", "http://example.test/theme.passthm"),
            ("wallpaperID", "../bad")
        ] {
            var broken = theme
            broken[field] = value
            try rejected([broken])
        }
        var tooLarge = theme
        tooLarge["byteCount"] = 50 * 1024 * 1024 + 1
        try rejected([tooLarge])
        var invalidDemo = theme
        invalidDemo["demoURL"] = "https://example.test/live.html"
        invalidDemo["demoSha256"] = digest
        invalidDemo["demoByteCount"] = 100
        try rejected([invalidDemo])
        print("PASS: valid catalog; schema, duplicate, URL, hash, size, ID and demo restrictions")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-catalog-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryModels.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryCatalog.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
