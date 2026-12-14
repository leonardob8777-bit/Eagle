#!/usr/bin/env python3
"""Run the real wallpaper movie importer against temporary files on the host."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
movie_source = (repo / app_source_path("EagleServices/Wallpapers/EagleWallpaperMovie.swift")).read_text()
assert "EagleBoundedDownloadedData.copyLocalFile(" in movie_source
assert "fm.copyItem(at: source, to: destination)" not in movie_source
with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-drafts-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(repo / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
        str(repo / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(repo / app_source_path("EagleServices/Wallpapers/EagleWallpaperMovie.swift")),
        str(repo / "scripts/verify_wallpaper_draft_lifecycle.swift"),
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=30)
