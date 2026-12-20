#!/usr/bin/env python3
"""Exercise gallery diagnostics with a recording adapter and no device access."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
sources = [
    app_source_path("EagleCore/Localization/EagleLocalization.swift"),
    app_source_path("EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
    app_source_path("EagleCore/Wallpapers/EagleWallpaperError.swift"),
    app_source_path("EagleServices/Wallpapers/EaglePosterBoardDiagnosticService.swift"),
    app_source_path("config/EagleChineseText.swift"),
    app_source_path("config/EagleRussianText.swift"),
    app_source_path("config/EagleVietnameseText.swift"),
    "scripts/verify_posterboard_diagnostics.swift",
]
with tempfile.TemporaryDirectory(prefix="eagle-poster-diagnostics-") as directory:
    binary = Path(directory) / "verify"
    for version in ("5", "6"):
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", version,
            "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
            *[str(repo / path) for path in sources], "-o", str(binary),
        ], check=True)
        subprocess.run([str(binary)], check=True, timeout=20)
