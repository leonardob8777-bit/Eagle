#!/usr/bin/env python3
"""Exercise the view's real selection gate with controlled async completion."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/wallpapers/AnimatedWallpapersView.swift")).read_text()
gate = declaration(view, "@MainActor\nstruct EagleWallpaperSelectionGate {")
assert "selectionGate.disappear()" in view
assert view.count("selectionGate.accepts(selection)") == 3
assert "selectionTask?.cancel()" in view
assert "updatePlayback()" in view
playback = declaration(view, "    private func updatePlayback()")
assert "preparePreviewPlaybackIfNeeded()" in playback
assert "scenePhase == .background" in playback and "releasePreviewPlayback()" in playback
release = declaration(view, "    private func releasePreviewPlayback()")
assert release.index("player?.pause()") < release.index("player?.replaceCurrentItem(with: nil)")
assert release.index("player?.replaceCurrentItem(with: nil)") < release.index("player = nil")
disappear = view[view.index("        .onDisappear {"):view.index("        .onChange(of: message)")]
assert "releasePreviewPlayback()" in disappear

with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-selection-") as folder:
    source = Path(folder) / "Gate.swift"
    source.write_text("import Foundation\n\n" + gate + "\n\n" + (
        root / "scripts/verify_wallpaper_selection_lifecycle.swift"
    ).read_text())
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=30)
