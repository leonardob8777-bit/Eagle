#!/usr/bin/env python3
"""Compare unreadable-file diagnostics with the pre-extraction implementation."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    reference = subprocess.check_output(
        ["git", "show", "1057b15:lara/views/fm/FileSystemHelpers.swift"],
        cwd=root,
        text=True,
    )
    method = declaration(reference, "static func unreadabledetails(")
    fixture = (root / "scripts/verify_file_metadata_diagnostics.swift").read_text()
    fixture += "\nnonisolated enum ReferenceMetadata {\n    " + method + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-file-metadata-") as temporary:
        work = Path(temporary)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / app_source_path("EagleAdapters/Files/EagleFileMetadata.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileInformation.swift")),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), temporary], check=True, timeout=20)


if __name__ == "__main__":
    main()
