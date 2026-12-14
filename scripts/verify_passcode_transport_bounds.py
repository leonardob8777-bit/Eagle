#!/usr/bin/env python3
"""Exercise bounded production Passcode transport reads without network."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
transport = (root / app_source_path("EagleAdapters/Passcode/EaglePasscodeGalleryTransport.swift")).read_text()
bounded = (root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")).read_text()
assert "EagleBoundedDownloadedData.fetch" in transport
assert "URLSession.shared.data(" not in transport
assert "URLSession.shared.downloadTask(with: request)" in bounded
assert "totalBytesWritten > maximumBytes" in bounded

with tempfile.TemporaryDirectory(prefix="eagle-passcode-transport-bounds-") as folder:
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/Passcode/EaglePasscodeGalleryTransport.swift")),
        str(root / "scripts/verify_passcode_transport_bounds.swift"),
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=30)
