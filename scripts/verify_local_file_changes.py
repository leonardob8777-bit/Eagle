#!/usr/bin/env python3
"""Exercise the production file creation and rename adapter on scratch files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        "scripts/verify_local_file_changes.swift",
        app_source_path("EagleAdapters/Files/EagleLocalFileChanges.swift"),
        app_source_path("EagleAdapters/Files/EagleLocalFileAttributes.swift"),
        app_source_path("EagleAdapters/Files/EagleFileStagingDirectory.swift"),
        app_source_path("EagleAdapters/Files/EagleFilePaths.swift"),
        app_source_path("EagleCore/Files/EagleFileItem.swift"),
        app_source_path("EagleCore/Files/EagleFileModels.swift"),
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-local-file-changes-") as directory:
        work = Path(directory)
        binary = work / "verify"
        scratch = work / "files"
        scratch.mkdir()
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *[str(root / source) for source in sources], "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(scratch)], check=True, timeout=30)


if __name__ == "__main__":
    main()
