#!/usr/bin/env python3
"""Exercise Composer's real frame completion state with deterministic callbacks."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
BATCH = ROOT / app_source_path("EagleAdapters/Styles/EagleComposerFrameBatch.swift")
VIDEO = ROOT / app_source_path("EagleAdapters/Styles/EagleComposerVideo.swift")
FIXTURE = ROOT / "scripts/verify_eagle_composer_frame_batch.swift"


def main() -> None:
    video = VIDEO.read_text()
    assert "generateCGImagesAsynchronously(forTimes: times) { [weak batch]" in video
    assert "batch?.receive(" in video
    assert "batch.armWatchdog(afterNanoseconds: 90_000_000_000)" in video
    with tempfile.TemporaryDirectory(prefix="eagle-composer-frame-batch-") as temporary:
        binary = Path(temporary) / "check"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "6",
            "-strict-concurrency=complete", "-warnings-as-errors",
            str(BATCH), str(FIXTURE), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
