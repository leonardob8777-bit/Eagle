#!/usr/bin/env python3
"""Reject excessive .tendies ZIP entries before extracting temporary files."""
from pathlib import Path
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]


def package(at: Path, entry_count: int, unsafe_first: bool = False) -> None:
    with zipfile.ZipFile(at, "w", compression=zipfile.ZIP_STORED) as archive:
        if unsafe_first:
            # If extraction starts, the real parser logs this first entry.
            archive.writestr("../unsafe-sentinel/", b"")
        for index in range(entry_count):
            if unsafe_first and index == 0:
                continue
            archive.writestr(f"unused-{index:04d}/", b"")


with tempfile.TemporaryDirectory(prefix="eagle-tendies-entry-limit-") as directory:
    work = Path(directory)
    accepted = work / "accepted.tendies"
    rejected = work / "rejected.tendies"
    package(accepted, 4096)
    package(rejected, 4097, unsafe_first=True)

    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(ROOT / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")),
        str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(ROOT / app_source_path("EagleCore/Wallpapers/EagleTendiesPackage.swift")),
        str(ROOT / "scripts/verify_tendies_entry_limit.swift"),
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(accepted), str(rejected)], check=True, timeout=40)
