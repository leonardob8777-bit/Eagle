#!/usr/bin/env python3
"""Exercise the real installer and parser with a recording PosterBoard adapter."""
from pathlib import Path
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
installer = repo / app_source_path("EagleServices/Wallpapers/EagleTendiesInstaller.swift")
current = installer.read_text()
assert "guard access.canRead || descriptors.count == 1" in current
assert "EagleWallpaperError.prepareRequiredForMultipleWallpapers" in current
assert "if recoveryFailed { throw EagleWallpaperError.restoreUnverified }" in current
view = (repo / app_source_path("views/wallpapers/WallpaperGalleryView.swift")).read_text()
assert "struct TendiesInstallResult" not in view and "enum TendiesInstaller" not in view

with tempfile.TemporaryDirectory(prefix="eagle-tendies-installer-") as directory:
    folder = Path(directory)
    package = folder / "fixture.tendies"
    with zipfile.ZipFile(package, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for index in range(3):
            root = f"Descriptors/{index}/"
            archive.writestr(root + "com.apple.posterkit.provider.descriptor.identifier", str(index))
            archive.writestr(root + "versions/1/payload", b"fixture")
    single = folder / "single.tendies"
    with zipfile.ZipFile(single, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("Descriptors/one/com.apple.posterkit.provider.descriptor.identifier", "one")
        archive.writestr("Descriptors/one/versions/1/payload", b"fixture")
    binary = folder / "verify"
    paths = [
        app_source_path("EagleCore/Localization/EagleLocalization.swift"),
        app_source_path("EagleCore/Archives/EagleZIPArchive.swift"),
        app_source_path("EagleCore/Wallpapers/EagleTendiesPackage.swift"),
        app_source_path("EagleCore/Wallpapers/EagleWallpaperError.swift"),
        app_source_path("EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
        "scripts/verify_tendies_installer.swift",
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(repo / path) for path in paths], str(installer), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(package), str(single)], check=True, timeout=20)
