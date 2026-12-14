#!/usr/bin/env python3
"""Compile and run real Gallery frame generation with a bounded GIF decode."""

from pathlib import Path
import os
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "EagleSources/EagleCore/Media/EagleCustomMediaModels.swift",
    "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift",
    "EagleSources/EagleAdapters/Media/EagleCustomMediaFramePackage.swift",
    "scripts/verify_eagle_custom_media_frames.swift",
]


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-media-frames-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(
            ["swiftc", "-parse-as-library", "-swift-version", "6", *SOURCES, "-o", str(binary)],
            cwd=ROOT, check=True, timeout=60,
        )
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
        with tempfile.TemporaryDirectory(prefix="eagle-frame-partial-") as isolated:
            env = dict(os.environ, TMPDIR=isolated)
            subprocess.run([str(binary), "--partial-write"], cwd=ROOT,
                           env=env, check=True, timeout=30)


if __name__ == "__main__":
    main()
