#!/usr/bin/env python3
"""Compare production PNG backup/restore to the previous implementation on scratch files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    previous = subprocess.check_output([
        "git", "show", "0f1d203:lara/classes/tweaks/darkboard/IconThemeManager.swift",
    ], cwd=root, text=True)
    methods = "\n\n".join(declaration(previous, marker) for marker in (
        "    func backupIconURL(", "    func backedUpIconURL(",
        "    func backUpPNGIcons(", "    func restorePNGIcons(",
    ))
    fixture = (root / "scripts/verify_icon_backup_files.swift").read_text()
    fixture += "\n@MainActor extension ReferenceBackups {\n" + methods + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-icon-backups-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        scratch = work / "files"
        scratch.mkdir()
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / app_source_path("EagleAdapters/IconThemes/EagleIconBackupFiles.swift")),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(scratch)], check=True, timeout=40)


if __name__ == "__main__":
    main()
