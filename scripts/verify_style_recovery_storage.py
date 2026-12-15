#!/usr/bin/env python3
"""Verify recovery-directory migration with the production adapter in scratch space."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift"),
        app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift"),
        app_source_path("EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift"),
        app_source_path("EagleAdapters/Styles/EagleStyleRecoveryStorage.swift"),
        "scripts/verify_style_recovery_storage.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-recovery-storage-fixture-") as directory:
        work = Path(directory)
        view = (root / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
        extracted = "import Foundation\n\n"
        for marker in ("final class CompleteStyleUndoStore {", "private final class CompletePasscodeOriginalStore {"):
            block = declaration(view, marker)
            original = "    private let storage = EagleStyleRecoveryStorage.shared"
            assert block.count(original) == 1, "Store storage boundary changed"
            block = block.replace(original, "    private let storage = RecoveryStorageFixture.storeAdapter", 1)
            if marker.startswith("private "):
                block = block.replace("private final class", "final class", 1)
            extracted += "@MainActor\n" + block + "\n\n"
        extracted += "@MainActor\n" + declaration(view, "private enum CompleteStyleRecoveryReads {") + "\n"
        assert "EagleStyleRecoveryStorage.shared" not in extracted, "Fixture retained application storage"
        stores = work / "Stores.swift"
        stores.write_text(extracted)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *[str(root / source) for source in sources], str(stores), "-o", str(binary),
        ], check=True, timeout=120)
        scratch = work / "files"
        scratch.mkdir()
        subprocess.run([str(binary), str(scratch), "suite"], check=True, timeout=60)
        for phase in ("stores-success", "stores-failure", "seed", "clear", "reopen"):
            subprocess.run([str(binary), str(scratch), phase], check=True, timeout=30)
    print("PASS: production recovery storage, isolated files and fresh-process authority; no native operations or app stores")


if __name__ == "__main__":
    main()
