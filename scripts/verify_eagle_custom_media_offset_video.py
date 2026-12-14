#!/usr/bin/env python3
"""Compile and run the real delayed-video import/frame check on macOS."""

from pathlib import Path
import shlex
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "EagleSources/EagleCore/Media/EagleCustomMediaModels.swift",
    "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift",
    "EagleSources/EagleAdapters/Media/EagleCustomMediaFramePackage.swift",
    "EagleSources/EagleAdapters/Media/EagleCustomMediaImport.swift",
    "scripts/verify_eagle_custom_media_offset_video.swift",
]


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-offset-video-") as temporary:
        binary = str(Path(temporary) / "check")
        command = ["swiftc", "-parse-as-library", "-swift-version", "6", *SOURCES, "-o", binary]
        print("+ " + shlex.join(command), flush=True)
        subprocess.run(command, cwd=ROOT, check=True, timeout=60)
        subprocess.run([binary], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
