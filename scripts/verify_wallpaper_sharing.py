#!/usr/bin/env python3
"""Verify wallpaper image export with UIKit and simulated responses in iOS Simulator."""
from pathlib import Path
import argparse
import json
import os
import platform
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path
from eagle_simulator_fixture_device import shared_simulator

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--device", help="Use an already booted iOS Simulator for diagnosis")
args = parser.parse_args()
share_source = (repo / app_source_path("EagleServices/Wallpapers/EagleWallpaperShareService.swift")).read_text()
assert "EagleBoundedDownloadedData.fetch" in share_source
assert "URLSession.shared.data(" not in share_source
def run(*args, timeout=60):
    return subprocess.check_output(list(args), text=True, timeout=timeout).strip()

sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
runtimes = json.loads(run("xcrun", "simctl", "list", "runtimes", "-j"))["runtimes"]
runtime = next(r for r in runtimes if r["isAvailable"] and r["name"].startswith("iOS ")
               and platform.machine() in r["supportedArchitectures"])
device_type = next(d["identifier"] for d in runtime["supportedDeviceTypes"] if d["productFamily"] == "iPhone")
sources = [
    app_source_path("EagleCore/Localization/EagleLocalization.swift"),
    app_source_path("EagleCore/Wallpapers/EagleWallpaper.swift"),
    app_source_path("EagleCore/Wallpapers/EagleWallpaperError.swift"),
    app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift"),
    app_source_path("EagleServices/Wallpapers/EagleWallpaperShareService.swift"),
    "scripts/verify_wallpaper_sharing.swift",
]
with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-share-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-default-isolation", "MainActor",
        "-target", f"{platform.machine()}-apple-ios16.0-simulator", "-sdk", sdk,
        *[str(repo / source) for source in sources], "-o", str(binary),
    ], check=True, timeout=60)
    booted_device = (
        args.device or shared_simulator(runtime["identifier"])
        or os.environ.get("EAGLE_TEST_BOOTED_SIMULATOR")
    )
    owned_device = booted_device is None
    device = booted_device or run("xcrun", "simctl", "create", f"Eagle-Share-{uuid.uuid4().hex[:8]}", device_type, runtime["identifier"])
    try:
        if owned_device:
            run("xcrun", "simctl", "boot", device)
            run("xcrun", "simctl", "bootstatus", device, "-b", timeout=300)
        print(run("xcrun", "simctl", "spawn", device, str(binary)), flush=True)
    finally:
        if owned_device:
            subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True, timeout=30)
            run("xcrun", "simctl", "delete", device)
