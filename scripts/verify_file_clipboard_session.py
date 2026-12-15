#!/usr/bin/env python3
"""Exercise production clipboard source binding with injected native callbacks."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-clipboard-session-") as temporary:
    binary = Path(temporary) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "scripts/verify_file_clipboard_session.swift"),
        str(root / app_source_path("EagleAdapters/Files/EagleFileClipboard.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
        "-o", str(binary),
    ], cwd=root, check=True, timeout=70)
    subprocess.run([str(binary)], cwd=root, check=True, timeout=20)
