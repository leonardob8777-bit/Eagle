#!/usr/bin/env python3
"""Exercise the production ImageIO preview helper with a real compressed image."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    helper = root / app_source_path("EagleAdapters/Files/EagleFileImagePreviewDecoder.swift")
    fixture = root / "scripts/verify_file_image_preview_decoder.swift"
    with tempfile.TemporaryDirectory(prefix="eagle-image-preview-") as directory:
        executable = Path(directory) / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(helper), str(fixture), "-o", str(executable),
        ], check=True, timeout=55)
        subprocess.run([str(executable)], check=True, timeout=20)


if __name__ == "__main__":
    main()
