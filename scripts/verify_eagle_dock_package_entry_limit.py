#!/usr/bin/env python3
"""Exercise the real Dock ZIP constructor at the entry-count boundary."""

from io import BytesIO
from pathlib import Path
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path


def archive_with_entries(total):
    data = BytesIO()
    with zipfile.ZipFile(data, "w", compression=zipfile.ZIP_STORED) as archive:
        for number in range(total - 1):
            archive.writestr(f"directory-{number:04d}/", b"")
        archive.writestr("frame01.png", b"small frame placeholder")
    return data.getvalue()


repo = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-dock-entry-limit-") as directory:
    work = Path(directory)
    (work / "accepted.zip").write_bytes(archive_with_entries(4096))
    (work / "rejected.zip").write_bytes(archive_with_entries(4097))
    harness = work / "EntryLimit.swift"
    harness.write_text("""import Foundation

@main
private enum EntryLimitContract {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let accepted = try Data(contentsOf: root.appendingPathComponent("accepted.zip"))
        let rejected = try Data(contentsOf: root.appendingPathComponent("rejected.zip"))
        let valid = try EagleDockGalleryPackageArchive(data: accepted, frameCount: 1, log: { _ in })
        precondition(valid.files.count == 1 && valid.files[0].path == "frame01.png")
        do {
            _ = try EagleDockGalleryPackageArchive(data: rejected, frameCount: 1, log: { _ in })
            preconditionFailure("ZIP with 4097 entries reached Dock inventory")
        } catch ZipError.corruptArchive(let message) {
            precondition(message == "ZIP entry count exceeds the import limit")
        }
        print("PASS: 4096-entry package accepted; 4097-entry package rejected before inventory")
    }
}
""")
    binary = work / "verify"
    flags = ["-swift-version", "5", "-default-isolation", "MainActor",
             "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library"]
    subprocess.run([
        "swiftc", *flags,
        str(repo / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")),
        str(repo / app_source_path("EagleCore/DockGallery/EagleDockGalleryPackageInventory.swift")),
        str(repo / app_source_path("EagleCore/DockGallery/EagleDockGalleryPackageArchive.swift")),
        str(harness), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(work)], check=True, timeout=30)
