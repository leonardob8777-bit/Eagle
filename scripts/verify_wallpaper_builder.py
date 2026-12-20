#!/usr/bin/env python3
"""Run the production wallpaper builder in a temporary iOS Simulator."""
from pathlib import Path
import json
import platform
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path
from eagle_simulator_fixture_device import shared_simulator
from eagle_wallpaper_builder_contract import verify_builder_source
from eagle_wallpaper_error_contract import verify_error_source

repo = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/wallpapers/AnimatedWallpapersView.swift")
builder_path = app_source_path("EagleServices/Wallpapers/EagleWallpaperBuilder.swift")
builder = (repo / builder_path).read_text()
verify_builder_source(builder)
error_path = app_source_path("EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift")
verify_error_source((repo / error_path).read_text())
view = (repo / view_path).read_text()
assert "enum AnimatedWallpaperBuilder" not in view and "enum AnimatedWallpaperError" not in view
assert "AnimatedWallpaperBuilder.maximumDuration" in view
installer = (repo / app_source_path("EagleServices/Wallpapers/EagleAnimatedWallpaperInstaller.swift")).read_text()
styles = (repo / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
assert "completedBuild?.cleanup()" in installer and "completedBuild?.cleanup()" in styles
assert "removeItem(at: buildRoot)" not in installer
assert "removeItem(at: workingRoot)" not in styles

def run(*args, timeout=60):
    return subprocess.check_output(list(args), text=True, timeout=timeout).strip()

runtimes = json.loads(run("xcrun", "simctl", "list", "runtimes", "-j"))["runtimes"]
runtime = next(r for r in runtimes if r["isAvailable"] and r["name"].startswith("iOS ")
               and platform.machine() in r["supportedArchitectures"])
device_type = next(d["identifier"] for d in runtime["supportedDeviceTypes"] if d["productFamily"] == "iPhone")
sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-builder-") as directory:
    binary = Path(directory) / "verify"
    sources = [
        app_source_path("EagleCore/Localization/EagleLocalization.swift"), error_path,
        builder_path, "scripts/verify_wallpaper_builder.swift",
    ]
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-target", f"{platform.machine()}-apple-ios16.0-simulator",
        "-sdk", sdk, *[str(repo / source) for source in sources], "-o", str(binary),
    ], check=True, timeout=60)
    shared_device = shared_simulator(runtime["identifier"])
    device = shared_device or run(
        "xcrun", "simctl", "create", f"Eagle-Builder-{uuid.uuid4().hex[:8]}",
        device_type, runtime["identifier"]
    )
    try:
        if not shared_device:
            run("xcrun", "simctl", "boot", device)
            run("xcrun", "simctl", "bootstatus", device, "-b", timeout=300)
        # A fresh iOS 26 Simulator can spend over a minute initializing Metal
        # for the first AVAssetWriter frame, before this fixture reaches Eagle.
        print(run("xcrun", "simctl", "spawn", device, str(binary), timeout=180), flush=True)
    finally:
        if not shared_device:
            subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True, timeout=30)
            run("xcrun", "simctl", "delete", device)
