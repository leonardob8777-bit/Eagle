#!/usr/bin/env python3
"""Exercise production file bounds without network access or a device."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-font-bounds-") as folder:
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")),
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
        str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
        str(root / "scripts/verify_font_repository_bounds.swift"),
        "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
