#!/usr/bin/env python3
"""Exercise composition migration and frozen store behavior on scratch files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    store = app_source_path("EagleAdapters/Styles/EagleCompositionStore.swift")
    reference = subprocess.check_output(["git", "show", f"bc9c754:{store}"], cwd=root, text=True)
    assert reference.count("EagleCompositionStore") == 2
    reference = reference.replace("EagleCompositionStore", "ReferenceCompositionStore")
    sources = [
        app_source_path("EagleCore/Styles/EagleCompleteStyleCatalog.swift"),
        app_source_path("EagleCore/Styles/EagleComposerIntensity.swift"),
        app_source_path("EagleCore/Styles/EagleSavedComposition.swift"),
        app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift"),
        store, "scripts/verify_composition_store.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-composition-fixture-") as directory:
        work = Path(directory)
        frozen = work / "Reference.swift"
        frozen.write_text(reference)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *[str(root / source) for source in sources], str(frozen), "-o", str(binary),
        ], cwd=root, check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=60)
        process_root = work / "eagle-composition-fixture-process"
        for stage in ("migrate", "save", "clear", "reload-empty"):
            subprocess.run([str(binary), stage, str(process_root)], check=True, timeout=30)


if __name__ == "__main__":
    main()
