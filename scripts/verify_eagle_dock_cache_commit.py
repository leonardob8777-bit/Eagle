#!/usr/bin/env python3
"""Verify Dock cache publication and recovery with scratch files only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
commit = repo / app_source_path("EagleCore/DockGallery/EagleDockGalleryCacheCommit.swift")
source = commit.read_text()
assert "fileManager.removeItem(at: destination)" not in source
assert "CommitError.recoveryFailed" in source
assert "fileManager.moveItem(at: previous, to: destination)" in source

with tempfile.TemporaryDirectory(prefix="eagle-dock-cache-commit-") as folder:
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(repo / app_source_path("EagleCore/DockGallery/EagleDockGalleryTheme.swift")),
        str(commit), str(repo / "scripts/verify_eagle_dock_cache_commit.swift"),
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), folder], check=True, timeout=30)
