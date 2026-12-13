#!/usr/bin/env python3
"""Exercise the wallpaper transport with temporary files and simulated responses."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
transport_source = (repo / app_source_path("EagleAdapters/Wallpapers/EagleWallpaperGalleryTransport.swift")).read_text()
assert "EagleBoundedDownloadedData.fetch" in transport_source
assert "URLSession.shared.data(" not in transport_source
core = repo / app_source_path("EagleCore")
sources = [
    core / "Localization/EagleLocalization.swift",
    core / "Archives/EagleZIPArchive.swift",
    *(core / f"Wallpapers/{name}.swift" for name in (
        "EagleWallpaper", "EagleWallpaperCatalog", "EagleWallpaperError", "EagleTendiesPackage",
    )),
    repo / app_source_path("EagleAdapters/Network/EagleBoundedDownloadedData.swift"),
    repo / app_source_path("EagleAdapters/Wallpapers/EagleWallpaperGalleryTransport.swift"),
    repo / "scripts/verify_wallpaper_gallery_transport.swift",
]
with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-transport-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete",
        "-warnings-as-errors", *map(str, sources), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], cwd=directory, check=True)
