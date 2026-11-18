#!/usr/bin/env python3
"""Verify Dock catalog/path containment with real production code and scratch files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
core = root / app_source_path("EagleCore/DockGallery")
sources = [core / name for name in (
    "EagleDockGalleryTheme.swift", "EagleDockGalleryCatalog.swift",
    "EagleDockGalleryCacheDirectory.swift", "EagleDockGalleryStagingDirectory.swift",
    "EagleDockGalleryCacheCommit.swift",
)]
with tempfile.TemporaryDirectory(prefix="eagle-dock-cache-scope-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *map(str, sources), str(root / "scripts/verify_eagle_dock_cache_scope.swift"), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary), directory], check=True, timeout=20)
