#!/usr/bin/env python3
"""Compile the production photo importer and verify its owned snapshot."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "EagleSources/EagleCore/Media/EagleCustomMediaModels.swift",
    "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift",
    "EagleSources/EagleAdapters/Media/EagleCustomMediaFramePackage.swift",
    "EagleSources/EagleAdapters/Media/EagleCustomMediaImport.swift",
    "scripts/verify_eagle_custom_media_photo_snapshot.swift",
]


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-photo-snapshot-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(
            ["swiftc", "-parse-as-library", "-swift-version", "6", *SOURCES, "-o", str(binary)],
            cwd=ROOT, check=True, timeout=60,
        )
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    main()
