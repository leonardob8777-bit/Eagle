#!/usr/bin/env python3
"""Exercise data migration using real staging trees and production policy."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-migration-data-policy-") as directory:
    binary = Path(directory) / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(ROOT / "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift"),
        str(ROOT / "EagleSources/EagleCore/Migration/EagleMigrationDataPolicy.swift"),
        str(ROOT / "scripts/verify_eagle_migration_data_policy.swift"), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=45)
