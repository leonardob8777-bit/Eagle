#!/usr/bin/env python3
"""Compare file search and copy naming with their pre-extraction behavior."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    reference = subprocess.check_output(
        ["git", "show", "bb0ecc3:lara/views/fm/FileSystemHelpers.swift"],
        cwd=root,
        text=True,
    )
    methods = "\n\n    ".join(
        declaration(reference, marker)
        for marker in ("static func recsearchsbx(", "static func uniquepath(")
    )
    fixture = (root / "scripts/verify_file_paths.swift").read_text()
    fixture += "\nnonisolated enum ReferenceFilePaths {\n    " + methods + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-file-paths-") as directory:
        work = Path(directory)
        code = work / "Fixture.swift"
        code.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(code),
            str(root / app_source_path("EagleAdapters/Files/EagleFilePaths.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=20)


if __name__ == "__main__":
    main()
