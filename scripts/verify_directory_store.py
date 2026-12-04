#!/usr/bin/env python3
"""Exercise serialized directory results, cancellation and presentation with fake reads."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-directory-store-") as temporary:
    work = Path(temporary)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "scripts/verify_directory_store.swift"),
        str(root / app_source_path("EagleServices/Files/EagleDirectoryStore.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileCollection.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
        str(root / app_source_path("EagleAdapters/Files/EagleFilePaths.swift")),
        "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary), temporary], check=True, timeout=20)
