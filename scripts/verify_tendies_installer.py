#!/usr/bin/env python3
"""Exercise the real installer and parser with a recording PosterBoard adapter."""
from pathlib import Path
import subprocess
import tempfile
import zipfile

repo = Path(__file__).resolve().parents[1]
installer = repo / "lara/EagleServices/Wallpapers/EagleTendiesInstaller.swift"
view_path = "lara/views/wallpapers/WallpaperGalleryView.swift"
previous = subprocess.check_output(["git", "show", f"d0d5107:{view_path}"], cwd=repo, text=True)
start = previous.index("nonisolated struct TendiesInstallResult:")
assert installer.read_text() == "import Foundation\n\n" + previous[start:].replace(
    "                log: log\n", "                log: { log($0) }\n", 1
)
view = (repo / view_path).read_text()
assert "struct TendiesInstallResult" not in view and "enum TendiesInstaller" not in view

with tempfile.TemporaryDirectory(prefix="eagle-tendies-installer-") as directory:
    folder = Path(directory)
    package = folder / "fixture.tendies"
    with zipfile.ZipFile(package, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for index in range(3):
            root = f"Descriptors/{index}/"
            archive.writestr(root + "com.apple.posterkit.provider.descriptor.identifier", str(index))
            archive.writestr(root + "versions/1/payload", b"fixture")
    binary = folder / "verify"
    paths = [
        "lara/EagleCore/Localization/EagleLocalization.swift",
        "lara/EagleCore/Archives/EagleZIPArchive.swift",
        "lara/EagleCore/Wallpapers/EagleTendiesPackage.swift",
        "lara/EagleCore/Wallpapers/EagleWallpaperError.swift",
        "lara/EagleCore/PosterBoard/EaglePosterBoardAccess.swift",
        "scripts/verify_tendies_installer.swift",
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(repo / path) for path in paths], str(installer), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(package)], check=True, timeout=20)
