#!/usr/bin/env python3
"""Check the animated installer with a controlled builder and recording writer."""
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
view_path = "lara/views/wallpapers/AnimatedWallpapersView.swift"
previous = subprocess.check_output(["git", "show", f"3530fcc:{view_path}"], cwd=repo, text=True)
start = previous.index("nonisolated private final class AnimatedWallpaperCancellation:")
end = previous.index("nonisolated enum PosterBoardWriter", start)
installer = repo / "lara/EagleServices/Wallpapers/EagleAnimatedWallpaperInstaller.swift"
expected = previous[start:end].replace(
    "final class AnimatedWallpaperInstaller:", "@MainActor\nfinal class EagleAnimatedWallpaperInstaller:", 1
).replace("LaraL10n", "EagleLocalization")
assert installer.read_text() == "import Combine\nimport Foundation\n\n" + expected.rstrip() + "\n"
view = (repo / view_path).read_text()
assert view.count("@StateObject private var installer = EagleAnimatedWallpaperInstaller(access: .live)") == 1
assert "class AnimatedWallpaperCancellation" not in view
assert "class AnimatedWallpaperInstaller" not in view
with tempfile.TemporaryDirectory(prefix="eagle-animated-installer-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(repo / "lara/EagleCore/Localization/EagleLocalization.swift"),
        str(installer), str(repo / "scripts/verify_animated_wallpaper_installer.swift"),
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
