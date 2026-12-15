#!/usr/bin/env python3
"""Keep .tendies descriptor metadata bounded without changing valid small packages."""
from pathlib import Path
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]


with tempfile.TemporaryDirectory(prefix="eagle-tendies-metadata-") as directory:
    root = Path(directory)
    oversized_archive = root / "oversized-metadata.tendies"
    with zipfile.ZipFile(oversized_archive, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(
            "Descriptors/one/Wallpaper.plist", bytes(32 * 1024 * 1024 + 1)
        )
    executable = root / "verify"
    sources = [
        "EagleCore/Archives/EagleZIPArchive.swift",
        "EagleCore/Networking/EagleBoundedDownloadedData.swift",
        "EagleCore/Wallpapers/EagleTendiesPackage.swift",
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(ROOT / app_source_path(path)) for path in sources],
        str(ROOT / "scripts/verify_tendies_metadata_bounds.swift"),
        "-o", str(executable),
    ], check=True, timeout=180)
    subprocess.run([str(executable), str(root), str(oversized_archive)],
                   check=True, timeout=180)
