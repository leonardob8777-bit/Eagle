#!/usr/bin/env python3
"""Run the production custom-media disk store against isolated temporary files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
sources = [
    root / app_source_path("EagleCore/Media/EagleCustomMediaModels.swift"),
    root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift"),
    root / app_source_path("EagleCore/Media/EagleCustomMediaDiskStore.swift"),
    root / "scripts/verify_eagle_custom_media_store.swift",
]
with tempfile.TemporaryDirectory(prefix="eagle-media-store-check-") as directory:
    binary = Path(directory) / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *map(str, sources), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=60)
