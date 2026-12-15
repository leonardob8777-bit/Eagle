#!/usr/bin/env python3
"""Exercise the real preview player after background release and reselection.

The macOS fixture checks local AVPlayer ownership only. It cannot prove a
SpringBoard effect, iOS renderer compatibility or device memory consumption.
"""

from pathlib import Path
import shlex
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
view = (ROOT / app_source_path("views/new/EagleCustomMediaView.swift")).read_text()
frames = (ROOT / app_source_path("EagleAdapters/Media/EagleCustomMediaFramePackage.swift")).read_text()
body = view[view.index("    var body: some View {"):view.index("    private var systemEffectSection:")]
phase_change = body[body.index("        .onChange(of: scenePhase) {"):
                    body.index("        .onChange(of: reduceMotion)")]
assert "phase == .background" in phase_change
assert phase_change.index("phase == .background") < phase_change.index("playback.stop()")
assert "phase == .active" in phase_change and "synchronizeSelection()" in phase_change
selection = declaration(view, "    private func synchronizeSelection()")
assert "asset.kind == .video && scenePhase != .background" in selection

player = declaration(view, "@MainActor\nprivate final class EagleCustomMediaPlayback: ObservableObject")
player = player.replace("private final class", "final class", 1)
timeline = declaration(frames, "nonisolated enum EagleCustomMediaVideoTimeline")

with tempfile.TemporaryDirectory(prefix="eagle-media-playback-") as temp:
    source = Path(temp) / "PlaybackProduction.swift"
    source.write_text("import AVFoundation\nimport Combine\nimport Foundation\n\n" + timeline + "\n\n" + player + "\n")
    binary = Path(temp) / "check"
    command = [
        "swiftc", "-parse-as-library", "-swift-version", "6",
        str(ROOT / app_source_path("EagleCore/Media/EagleCustomMediaModels.swift")),
        str(source), str(ROOT / "scripts/verify_eagle_custom_media_playback_lifecycle.swift"),
        "-o", str(binary),
    ]
    print("+ " + shlex.join(command), flush=True)
    subprocess.run(command, cwd=ROOT, check=True, timeout=75)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=25)
