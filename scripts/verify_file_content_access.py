#!/usr/bin/env python3
"""Exercise production file-content routing with scratch files and simulated VFS callbacks."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        "scripts/verify_file_content_access.swift",
        app_source_path("EagleAdapters/Files/EagleFileContentAccess.swift"),
        app_source_path("EagleAdapters/Files/EagleFileReader.swift"),
        app_source_path("EagleAdapters/Files/EagleFileMetadata.swift"),
        app_source_path("EagleAdapters/Files/EagleLocalFileAttributes.swift"),
        app_source_path("EagleCore/Files/EagleFileItem.swift"),
        app_source_path("EagleCore/Files/EagleFileContent.swift"),
        app_source_path("EagleCore/Files/EagleFileInformation.swift"),
        app_source_path("EagleCore/Access/EagleVFSReadAccess.swift"),
        app_source_path("EagleCore/Access/EagleVFSOperationGate.swift"),
        app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift"),
        app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift"),
        app_source_path("EagleServices/Files/EagleFileBrowserContentAccess.swift"),
    ]
    loader = (root / app_source_path("EagleAdapters/Files/EagleFilePreviewLoader.swift")).read_text()
    assert loader.count("import UIKit\n") == 1
    # The host has no UIKit. Only image decoding is replaced; routing, byte
    # limits, content formatting, metadata and filesystem operations are real.
    loader = loader.replace("import UIKit\n", "", 1)
    with tempfile.TemporaryDirectory(prefix="eagle-file-content-access-") as directory:
        work = Path(directory)
        preview = work / "Preview.swift"
        preview.write_text(loader)
        binary = work / "verify"
        scratch = work / "files"
        scratch.mkdir()
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(preview), *[str(root / source) for source in sources], "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(scratch)], check=True, timeout=40)


if __name__ == "__main__":
    main()
