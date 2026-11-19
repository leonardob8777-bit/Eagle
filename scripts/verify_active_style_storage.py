#!/usr/bin/env python3
"""Verify active-style migration against frozen behavior in isolated preferences."""
from pathlib import Path
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    reference = subprocess.check_output([
        "git", "show", "82c4040:EagleSources/EagleAdapters/Styles/EagleActiveStyleStorage.swift",
    ], cwd=root, text=True)
    declaration = "struct EagleActiveStyleStorage {"
    assert reference.count(declaration) == 1
    # Only the fixture type changes; its stored keys and method bodies remain frozen.
    reference = reference.replace(declaration, "struct ReferenceActiveStyleStorage {", 1)
    sources = [
        root / app_source_path("EagleCore/Styles/EagleCompleteStyleCatalog.swift"),
        root / app_source_path("EagleAdapters/Styles/EagleActiveStyleStorage.swift"),
        root / "scripts/verify_active_style_storage.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-active-style-migration-") as directory:
        work = Path(directory)
        frozen = work / "Reference.swift"
        frozen.write_text(reference)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *map(str, sources), str(frozen), "-o", str(binary),
        ], cwd=root, check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=60)
        suite = "eagle.active-style-migration.fixture.process." + uuid.uuid4().hex
        try:
            for stage in ("migrate", "reload-and-clear", "reload-empty"):
                subprocess.run([str(binary), stage, suite], check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", suite], check=True, timeout=30)


if __name__ == "__main__":
    main()
