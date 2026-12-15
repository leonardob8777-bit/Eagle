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

repo = Path(__file__).resolve().parents[1]
historic_view_path = "lara/views/wallpapers/AnimatedWallpapersView.swift"
view_path = app_source_path("views/wallpapers/AnimatedWallpapersView.swift")
previous = subprocess.check_output(["git", "show", f"0d0aa49:{historic_view_path}"], cwd=repo, text=True)
marker = "nonisolated enum AnimatedWallpaperBuilder"
start = previous.index(marker)
builder_path = app_source_path("EagleServices/Wallpapers/EagleWallpaperBuilder.swift")
builder = (repo / builder_path).read_text()
assert marker in builder
assert builder.count("EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory") == 2
assert builder.count("EagleWallpaperBuildDrafts.createOwnedDirectory(at: workingRoot)") == 2
assert builder.count("EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)") == 3
assert "func cleanup() -> Bool" in builder
assert "let renderer = UIGraphicsImageRenderer(size: size, format: format)" in builder
jpeg_renderer = (
    "        // targetSize is already in pixels. Avoid multiplying JPEG frame\n"
    "        // dimensions by the display scale (and the corresponding memory cost).\n"
    "        let format = UIGraphicsImageRendererFormat()\n"
    "        format.scale = 1\n"
    "        format.opaque = true\n"
    "        let renderer = UIGraphicsImageRenderer(size: size, format: format)"
)
assert builder.count(jpeg_renderer) == 1
# Keep the historical builder parity gate. Only the audited ownership and
# cleanup changes, plus the pre-existing 1x JPEG renderer, are normalized.
normalized = builder[builder.index(marker):]
identity_block = (
    "        let identity: EagleWallpaperDraftIdentity\n\n"
    "        @discardableResult\n"
    "        func cleanup() -> Bool {\n"
    "            EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)\n"
    "        }\n"
)
assert normalized.count(identity_block) == 1
normalized = normalized.replace(identity_block, "", 1)
for kind, source in [("poster", "video"), ("still", None)]:
    prefix = "EaglePoster" if kind == "poster" else "EagleStill"
    prune = (
        "        EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory, preserving: video)\n"
        if source else "        EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory)\n"
    )
    current_prolog = (
        prune
        + f"        let workingRoot = EagleWallpaperBuildDrafts.newDirectory(in: fm.temporaryDirectory, kind: .{kind})\n"
        + "        let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)\n"
        + "        let identity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: workingRoot)\n\n"
        + "        do {\n"
        + "            try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: false)"
    )
    legacy_prolog = (
        f'        let workingRoot = fm.temporaryDirectory.appendingPathComponent("{prefix}-\\(UUID().uuidString)", isDirectory: true)\n'
        + "        let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)\n"
        + "        try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: true)\n\n"
        + "        do {"
    )
    assert normalized.count(current_prolog) == 1
    normalized = normalized.replace(current_prolog, legacy_prolog, 1)
new_return = "return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL, identity: identity)"
old_return = "return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL)"
new_cleanup = "_ = EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)"
old_cleanup = "try? fm.removeItem(at: workingRoot)"
assert normalized.count(new_return) == 2 and normalized.count(new_cleanup) == 2
normalized = normalized.replace(new_return, old_return).replace(new_cleanup, old_cleanup)
normalized = normalized.replace(jpeg_renderer, "        let renderer = UIGraphicsImageRenderer(size: size)", 1)
assert normalized == previous[start:].replace("LaraL10n", "EagleLocalization")
error_start = previous.index("enum AnimatedWallpaperError:")
error_end = previous.index("nonisolated enum PosterBoardWriter", error_start)
error_path = app_source_path("EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift")
assert (repo / error_path).read_text() == "import Foundation\n\n" + previous[error_start:error_end].replace(
    "enum AnimatedWallpaperError:", "nonisolated enum AnimatedWallpaperError:", 1
).replace("LaraL10n", "EagleLocalization").rstrip() + "\n"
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
            run("xcrun", "simctl", "bootstatus", device, "-b", timeout=180)
        # A fresh iOS 26 Simulator can spend over a minute initializing Metal
        # for the first AVAssetWriter frame, before this fixture reaches Eagle.
        print(run("xcrun", "simctl", "spawn", device, str(binary), timeout=180), flush=True)
    finally:
        if not shared_device:
            subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True, timeout=30)
            run("xcrun", "simctl", "delete", device)
