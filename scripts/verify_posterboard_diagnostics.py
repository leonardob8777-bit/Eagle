#!/usr/bin/env python3
"""Exercise gallery diagnostics with a recording adapter and no device access."""
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
sources = [
    "lara/EagleCore/PosterBoard/EaglePosterBoardAccess.swift",
    "lara/EagleServices/Wallpapers/EaglePosterBoardDiagnosticService.swift",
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
