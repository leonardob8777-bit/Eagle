#!/usr/bin/env python3
"""Exercise the production local copy adapter on scratch files only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="eagle-local-file-copy-") as directory:
        work = Path(directory)
        binary = work / "verify"
        scratch = work / "files"
        scratch.mkdir()
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / "scripts/verify_local_file_copy.swift"),
            str(root / app_source_path("EagleAdapters/Files/EagleLocalFileCopy.swift")),
            str(root / app_source_path("EagleAdapters/Files/EagleFileStagingDirectory.swift")),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(scratch)], check=True, timeout=30)


if __name__ == "__main__":
    main()
