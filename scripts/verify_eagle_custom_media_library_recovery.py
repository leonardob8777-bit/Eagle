#!/usr/bin/env python3
"""Exercise production library recovery after an unreadable index."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
sources = [
    root / app_source_path("EagleCore/Media/EagleCustomMediaModels.swift"),
    root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift"),
    root / app_source_path("EagleCore/Media/EagleCustomMediaDiskStore.swift"),
    root / app_source_path("EagleAdapters/Media/EagleCustomMediaLibrary.swift"),
    root / "scripts/verify_eagle_custom_media_library_recovery.swift",
]
with tempfile.TemporaryDirectory(prefix="eagle-media-library-recovery-") as directory:
    binary = Path(directory) / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *map(str, sources), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
