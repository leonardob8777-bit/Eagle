#!/usr/bin/env python3
"""Run the production remote-media loader against local image edge cases."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
artwork = root / app_source_path(
    "other/media.xcassets/DockGalleryBubblegum.imageset/DockGalleryBubblegum.png"
)
with tempfile.TemporaryDirectory(prefix="eagle-remote-media-check-") as directory:
    binary = Path(directory) / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/EagleRemoteMediaLoader.swift")),
        str(root / "scripts/verify_eagle_remote_media_gate.swift"),
        "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary), str(artwork)], check=True, timeout=30)
