#!/usr/bin/env python3
"""Exercise overlapping passcode catalog responses without network or device work."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-passcode-refresh-order-") as folder:
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryModels.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryCatalog.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryPayload.swift")),
        str(root / app_source_path("EagleAdapters/Network/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/Passcode/EaglePasscodeGalleryTransport.swift")),
        str(root / app_source_path("EagleServices/Passcode/EaglePasscodeGalleryStore.swift")),
        str(root / "scripts/verify_passcode_refresh_order.swift"),
        "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
