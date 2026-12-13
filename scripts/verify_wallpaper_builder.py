#!/usr/bin/env python3
"""Run the production wallpaper builder in a temporary iOS Simulator."""
from pathlib import Path
import json
import platform
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
historic_view_path = "lara/views/wallpapers/AnimatedWallpapersView.swift"
view_path = app_source_path("views/wallpapers/AnimatedWallpapersView.swift")
previous = subprocess.check_output(["git", "show", f"0d0aa49:{historic_view_path}"], cwd=repo, text=True)
marker = "nonisolated enum AnimatedWallpaperBuilder"
start = previous.index(marker)
builder_path = app_source_path("EagleServices/Wallpapers/EagleWallpaperBuilder.swift")
builder = (repo / builder_path).read_text()
helper_start = builder.index("/// Removes only completed names from older Eagle builder sessions.")
helper_end = builder.index(marker)
builder = builder[:helper_start] + builder[helper_end:]
builder = builder.replace("import Darwin\n", "")
builder = builder.replace(
    "        EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory, preserving: video)\n"
    "        let workingRoot = EagleWallpaperBuildDrafts.newDirectory(in: fm.temporaryDirectory, kind: .poster)",
    '        let workingRoot = fm.temporaryDirectory.appendingPathComponent("EaglePoster-\\(UUID().uuidString)", isDirectory: true)',
)
builder = builder.replace(
    "        EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory)\n"
    "        let workingRoot = EagleWallpaperBuildDrafts.newDirectory(in: fm.temporaryDirectory, kind: .still)",
    '        let workingRoot = fm.temporaryDirectory.appendingPathComponent("EagleStill-\\(UUID().uuidString)", isDirectory: true)',
)
assert builder == (
    "import AVFoundation\nimport Foundation\nimport UIKit\n\n"
    + previous[start:].replace("LaraL10n", "EagleLocalization")
)
error_start = previous.index("enum AnimatedWallpaperError:")
error_end = previous.index("nonisolated enum PosterBoardWriter", error_start)
error_path = app_source_path("EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift")
assert (repo / error_path).read_text() == "import Foundation\n\n" + previous[error_start:error_end].replace(
    "enum AnimatedWallpaperError:", "nonisolated enum AnimatedWallpaperError:", 1
).replace("LaraL10n", "EagleLocalization").rstrip() + "\n"
view = (repo / view_path).read_text()
assert "enum AnimatedWallpaperBuilder" not in view and "enum AnimatedWallpaperError" not in view
assert "AnimatedWallpaperBuilder.maximumDuration" in view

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
    device = run("xcrun", "simctl", "create", f"Eagle-Builder-{uuid.uuid4().hex[:8]}", device_type, runtime["identifier"])
    try:
        run("xcrun", "simctl", "boot", device)
        run("xcrun", "simctl", "bootstatus", device, "-b", timeout=180)
        print(run("xcrun", "simctl", "spawn", device, str(binary)), flush=True)
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True, timeout=30)
        run("xcrun", "simctl", "delete", device)
