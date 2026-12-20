#!/usr/bin/env python3
"""Check file search and copy naming against a self-contained reference."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    reference = root / "scripts/fixtures/EagleFilePathsReference.swift"
    assert reference.is_file(), "File path reference fixture is missing"
    fixture = root / "scripts/verify_file_paths.swift"
    with tempfile.TemporaryDirectory(prefix="eagle-file-paths-") as directory:
        work = Path(directory)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(fixture), str(reference),
            str(root / app_source_path("EagleAdapters/Files/EagleFilePaths.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=20)


if __name__ == "__main__":
    main()
