#!/usr/bin/env python3
"""Verify icon preference migration against frozen behavior in isolated suites."""
from pathlib import Path
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    relative = app_source_path("EagleAdapters/IconThemes/EagleIconThemePreferences.swift")
    reference = subprocess.check_output(["git", "show", f"66758c4:{relative}"], cwd=root, text=True)
    declaration = "struct EagleIconThemePreferences {"
    assert reference.count(declaration) == 1
    # Only the fixture type changes. Original keys/getters/setters remain frozen.
    reference = reference.replace(declaration, "struct ReferenceIconThemePreferences {", 1)
    with tempfile.TemporaryDirectory(prefix="eagle-icon-preference-migration-") as directory:
        work = Path(directory)
        frozen = work / "Reference.swift"
        frozen.write_text(reference)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / relative), str(root / "scripts/verify_icon_theme_preferences.swift"),
            str(frozen), "-o", str(binary),
        ], cwd=root, check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=60)
        suite = "eagle.icon-preference-migration.fixture.process." + uuid.uuid4().hex
        try:
            for stage in ("migrate", "reload-and-clear", "reload-empty"):
                subprocess.run([str(binary), stage, suite], check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", suite], check=True, timeout=30)


if __name__ == "__main__":
    main()
