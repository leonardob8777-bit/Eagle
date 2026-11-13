#!/usr/bin/env python3
"""Exercise the wallpaper transport with temporary files and simulated responses."""
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
core = repo / "lara/EagleCore"
sources = [
    core / "Localization/EagleLocalization.swift",
    core / "Archives/EagleZIPArchive.swift",
    *(core / f"Wallpapers/{name}.swift" for name in (
        "EagleWallpaper", "EagleWallpaperCatalog", "EagleWallpaperError", "EagleTendiesPackage",
    )),
    repo / "lara/EagleAdapters/Wallpapers/EagleWallpaperGalleryTransport.swift",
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
