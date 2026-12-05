#!/usr/bin/env python3
"""Exercise icon-theme ZIP and PNG limits with real production readers."""

from pathlib import Path
import struct
import subprocess
import tempfile
import zipfile
import zlib


ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "EagleSources/EagleCore/Archives/EagleThemeArchiveExtractor.swift"
ZIP = ROOT / "EagleSources/EagleCore/Archives/EagleZIPArchive.swift"
IMAGE = ROOT / "EagleSources/EagleAdapters/IconThemes/EagleIconThemeImagePolicy.swift"
MANAGER = ROOT / "EagleSources/classes/tweaks/darkboard/IconThemeManager.swift"


def png(width: int, height: int) -> bytes:
    def chunk(kind: bytes, content: bytes) -> bytes:
        return struct.pack(">I", len(content)) + kind + content + struct.pack(
            ">I", zlib.crc32(kind + content)
        )

    pixels = (b"\x00" + b"\x44\x66\x88\xff" * width) * height
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(pixels))
        + chunk(b"IEND", b"")
    )


def main() -> None:
    manager = MANAGER.read_text()
    assert "try Data(contentsOf: workingURL).write(to: archivePath)" not in manager
    assert "try EagleThemeArchiveExtractor.copyArchive(at: workingURL, to: archivePath)" in manager
    assert manager.count("EagleIconThemeImagePolicy.validatedPNGData(at:") == 2

    fixture = r'''
import Foundation

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let valid = root.appendingPathComponent("valid.png")
        let wide = root.appendingPathComponent("wide.png")
        let large = root.appendingPathComponent("large.png")
        let symlink = root.appendingPathComponent("linked.png")
        precondition(EagleIconThemeImagePolicy.validatedPNGData(at: valid) != nil)
        precondition(EagleIconThemeImagePolicy.validatedPNGData(at: wide) == nil)
        precondition(EagleIconThemeImagePolicy.validatedPNGData(at: large) == nil)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: valid)
        precondition(EagleIconThemeImagePolicy.validatedPNGData(at: symlink) == nil)

        let normal = root.appendingPathComponent("normal.zip")
        let copied = try EagleThemeArchiveExtractor.readArchiveData(at: normal)
        precondition(copied.count > 1)
        do {
            _ = try EagleThemeArchiveExtractor.readArchiveData(
                at: normal, maximumBytes: copied.count - 1
            )
            preconditionFailure("Compressed input over the byte limit was accepted")
        } catch ZipError.corruptArchive { }
        let copiedURL = root.appendingPathComponent("copied.zip")
        try EagleThemeArchiveExtractor.copyArchive(
            at: normal, to: copiedURL, maximumBytes: copied.count
        )
        let copiedData = try Data(contentsOf: copiedURL)
        precondition(copiedData == copied)
        let rejectedURL = root.appendingPathComponent("rejected.zip")
        do {
            try EagleThemeArchiveExtractor.copyArchive(
                at: normal, to: rejectedURL, maximumBytes: copied.count - 1
            )
            preconditionFailure("Copy over the byte limit was accepted")
        } catch ZipError.corruptArchive { }
        precondition(!FileManager.default.fileExists(atPath: rejectedURL.path))

        let normalOutput = root.appendingPathComponent("normal-output", isDirectory: true)
        try EagleThemeArchiveExtractor.extract(
            at: normal, to: normalOutput, archiveLog: { _ in }, log: { _ in }
        )
        let icon = normalOutput.appendingPathComponent("IconBundles/com.example.png")
        precondition(EagleIconThemeImagePolicy.validatedPNGData(at: icon) != nil)
        let sidecarOutput = root.appendingPathComponent("sidecar-output", isDirectory: true)
        try EagleThemeArchiveExtractor.extract(
            at: root.appendingPathComponent("metadata-sidecars.zip"),
            to: sidecarOutput, archiveLog: { _ in }, log: { _ in }
        )
        let sidecarIcons = sidecarOutput.appendingPathComponent("IconBundles", isDirectory: true)
        let sidecarNames = try FileManager.default.contentsOfDirectory(atPath: sidecarIcons.path)
        precondition(sidecarNames == ["com.example.png"])
        precondition(EagleIconThemeImagePolicy.validatedPNGData(
            at: sidecarIcons.appendingPathComponent("com.example.png")
        ) != nil)
        precondition(!FileManager.default.fileExists(
            atPath: sidecarOutput.appendingPathComponent("__MACOSX").path
        ))
        precondition(!FileManager.default.fileExists(
            atPath: root.appendingPathComponent("skipped.bin").path
        ))
        let atLimitData = try Data(contentsOf: root.appendingPathComponent("at-limit.zip"))
        let atLimit = try ZipArchive(
            data: atLimitData, log: { _ in }, maximumEntries: 4096
        )
        precondition(atLimit.entries.count == 4096)

        for name in ["large-entry", "large-total", "many-entries"] {
            let output = root.appendingPathComponent(name + "-output", isDirectory: true)
            do {
                try EagleThemeArchiveExtractor.extract(
                    at: root.appendingPathComponent(name + ".zip"),
                    to: output, archiveLog: { _ in }, log: { _ in }
                )
                preconditionFailure("Oversized archive was accepted: " + name)
            } catch ZipError.corruptArchive { }
            let files = try FileManager.default.contentsOfDirectory(atPath: output.path)
            precondition(files.isEmpty, "Archive wrote files before rejecting " + name)
        }
        print("PASS: bounded icon ZIP input and expansion; large metadata sidecars skipped; PNG limits enforced")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-icon-theme-limits-") as directory:
        temp = Path(directory)
        (temp / "valid.png").write_bytes(png(2, 2))
        (temp / "wide.png").write_bytes(png(4097, 1))
        with (temp / "large.png").open("wb") as stream:
            stream.truncate(16 * 1024 * 1024 + 1)
        with zipfile.ZipFile(temp / "normal.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("IconBundles/com.example.png", (temp / "valid.png").read_bytes())
        metadata_payload = bytes(16 * 1024 * 1024 + 1)
        with zipfile.ZipFile(temp / "metadata-sidecars.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("IconBundles/com.example.png", (temp / "valid.png").read_bytes())
            archive.writestr("__MACOSX/._com.example.png", metadata_payload)
            archive.writestr("IconBundles/.DS_Store", metadata_payload)
            archive.writestr("IconBundles/._notes", metadata_payload)
            archive.writestr("../skipped.bin", metadata_payload)
        with zipfile.ZipFile(temp / "large-entry.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("large.bin", metadata_payload)
        payload = bytes(15 * 1024 * 1024)
        with zipfile.ZipFile(temp / "large-total.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for index in range(9):
                archive.writestr(f"item-{index}.bin", payload)
        with zipfile.ZipFile(temp / "many-entries.zip", "w") as archive:
            for index in range(4097):
                archive.writestr(f"item-{index}.bin", b"")
        with zipfile.ZipFile(temp / "at-limit.zip", "w") as archive:
            for index in range(4096):
                archive.writestr(f"item-{index}.bin", b"")

        harness = temp / "Checks.swift"
        harness.write_text(fixture)
        binary = temp / "check"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(ZIP), str(ARCHIVE), str(IMAGE), str(harness), "-o", str(binary),
        ], check=True, cwd=ROOT, timeout=90)
        subprocess.run([str(binary), str(temp)], check=True, cwd=ROOT, timeout=30)


if __name__ == "__main__":
    main()
