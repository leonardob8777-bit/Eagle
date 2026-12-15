#!/usr/bin/env python3
"""Check File and Wallpaper video preview ownership plus player lifecycle."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
file_view = (ROOT / app_source_path("views/fm/FileView.swift")).read_text()
file_preview = (ROOT / app_source_path("views/fm/EagleFileVideoPreview.swift")).read_text()
wallpaper = (ROOT / app_source_path("views/wallpapers/WallpaperGalleryView.swift")).read_text()
owner = (ROOT / app_source_path("EagleAdapters/Media/EagleVideoPreviewPlayback.swift")).read_text()
scene_change = declaration(owner, "    func sceneChanged(active: Bool, background: Bool)")
assert "Self.playbackWasRequested(" in scene_change

assert "EagleFileVideoPreview(url: url, playback: mediaPlayback).id(url)" in file_view
assert "VideoPlayer(player: AVPlayer(url: url))" not in file_view
assert "@StateObject private var mediaPlayback = EagleVideoPreviewPlayback()" in file_view
assert "@ObservedObject var playback: EagleVideoPreviewPlayback" in file_preview
load = declaration(file_view, "    private func load()")
assert load.index("mediaPlayback.disappear()") < load.index("resources.begin()")
cleanup = declaration(file_view, "    private func cleanup()")
assert cleanup.index("mediaPlayback.disappear()") < cleanup.index("resources.close()")
assert "playback.appear(url: url, autoplay: false, active: scenePhase == .active)" in file_preview
assert "playback.sceneChanged(active: phase == .active, background: phase == .background)" in file_preview
assert ".onDisappear { playback.disappear() }" in file_preview
gallery_preview = declaration(wallpaper, "private struct EagleWallpaperVideoPreview: View")
assert "@StateObject private var playback = EagleVideoPreviewPlayback()" in gallery_preview
assert "playback.appear(url: url, autoplay: true, active: scenePhase == .active)" in gallery_preview
assert "playback.appear(url: nextURL, autoplay: true, active: scenePhase == .active)" in gallery_preview
assert "playback.sceneChanged(active: phase == .active, background: phase == .background)" in gallery_preview
assert ".onDisappear { playback.disappear() }" in gallery_preview
assert "State(initialValue: AVPlayer(" not in gallery_preview

with tempfile.TemporaryDirectory(prefix="eagle-video-preview-") as temp:
    binary = Path(temp) / "check"
    subprocess.run([
        "swiftc", "-parse-as-library", "-swift-version", "6",
        str(ROOT / app_source_path("EagleAdapters/Media/EagleVideoPreviewPlayback.swift")),
        str(ROOT / "scripts/verify_eagle_video_preview_playback.swift"),
        "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=60)
    subprocess.run([
        str(binary), str(ROOT / app_source_path("other/EagleWelcomeIntro.mp4"))
    ], cwd=ROOT, check=True, timeout=20)
