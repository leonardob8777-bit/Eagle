#!/usr/bin/env python3
"""Exercise the production Dock cache-hit reader against hostile frame paths."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


repo = Path(__file__).resolve().parents[1]
core = repo / app_source_path("EagleCore/DockGallery")
image = (repo / app_source_path("EagleAdapters/DockGallery/EagleDockGalleryFrameImage.swift")).read_text()
receipt = (repo / app_source_path("EagleAdapters/DockGallery/EagleDockGalleryFrameReceipt.swift")).read_text()
reader = (core / "EagleDockGalleryCachedFrames.swift").read_text()
assert "static let maximumBytes = 16 * 1024 * 1024" in receipt
assert "static let maximumFrameBytes = EagleDockGalleryPNGHeader.maximumBytes" in receipt
assert "static let maximumTotalBytes = 64 * 1024 * 1024" in receipt
assert "private static let maximumFrameBytes = 16 * 1024 * 1024" in reader
assert "private static let maximumTotalBytes = 64 * 1024 * 1024" in reader
for method in ("static func validate(", "static func isValid("):
    body = image[image.index(method):]
    assert body.index("EagleDockGalleryPNGHeader.matches(data, width: theme.width, height: theme.height)") \
        < body.index("UIImage(data: data)")

with tempfile.TemporaryDirectory(prefix="eagle-dock-cache-fd-") as temporary:
    binary = Path(temporary) / "verify"
    subprocess.run([
        "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(core / "EagleDockGalleryTheme.swift"),
        str(core / "EagleDockGalleryCachedFrames.swift"),
        str(repo / "scripts/verify_dock_cache_fd_read.swift"), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), temporary], check=True, timeout=25)
