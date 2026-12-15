#!/usr/bin/env python3
"""Verify recovery-directory migration with the production adapter in scratch space."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    guardian = (root / app_source_path("views/system/EagleSystemView.swift")).read_text()
    refresh_pending = declaration(guardian, "    func refreshPending(retryImport: Bool = false)")
    assert refresh_pending.index("pendingStatus = .checking") < refresh_pending.index(
        "try await EagleStyleRecoveryStorage.shared.prepareInBackground(retry: retryImport)"
    ) < refresh_pending.index("EagleGuardianIO.shared.inspectPending(at: url)"), \
        "Guardian reports absence or inspects Pending before legacy import completes"
    assert "guardian.refreshPending(retryImport: true)" in guardian, \
        "Guardian lacks explicit Retry for a cached legacy import failure"
    storage = (root / app_source_path("EagleAdapters/Styles/EagleStyleRecoveryStorage.swift")).read_text()
    assert "if !retry, let backgroundFailure { throw backgroundFailure }" in storage, \
        "a cached failure can be erased by an implicit background attempt"
    assert "throw failureWithRetryInstruction(failure)" in storage, \
        "Styles error omits the Guardian Retry path"
    app = (root / "EagleSources/EagleApp.swift").read_text()
    assert app.index("EagleLocalization.vietnameseText =") < app.index(
        "EagleStyleRecoveryStorage.shared.prewarmLegacyImportIfPresent()"
    ), "legacy prewarm did not start early after translation setup"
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
        extracted = "import CryptoKit\nimport Darwin\nimport Foundation\n\n"
        for marker in ("final class CompleteStyleUndoStore {", "private final class CompletePasscodeOriginalStore {"):
            block = declaration(view, marker)
            original = "    private let storage = EagleStyleRecoveryStorage.shared"
            assert block.count(original) == 1, "Store storage boundary changed"
            block = block.replace(original, "    private let storage = RecoveryStorageFixture.storeAdapter", 1)
            if marker.startswith("private "):
                block = block.replace("private final class", "final class", 1)
            extracted += "@MainActor\n" + block + "\n\n"
        extracted += "@MainActor\n" + declaration(
            view, "private enum CompleteStyleRecoveryReads {"
        ).replace("private enum", "enum", 1) + "\n"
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
        subprocess.run([str(binary), str(scratch), "async-prepare"], check=True, timeout=60)
        for phase in ("stores-success", "stores-failure", "seed", "clear", "reopen"):
            subprocess.run([str(binary), str(scratch), phase], check=True, timeout=30)
        for seed, reopen in (("stale-seed", "stale-reopen"), ("same-seed", "same-reopen")):
            subprocess.run([str(binary), str(scratch), seed], check=True, timeout=30)
            subprocess.run([str(binary), str(scratch), reopen], check=True, timeout=30)
        reader = root / app_source_path("EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift")
        normal = "private static let maximumRecoveryBytes = 1_024 * 1_024 * 1_024"
        reduced = reader.read_text()
        assert reduced.count(normal) == 1, "Recovery read/write cap changed"
        reducedReader = work / "RecoveryFileReaderReducedCap.swift"
        reducedReader.write_text(reduced.replace(normal, "private static let maximumRecoveryBytes = 1_024 * 1_024 + 16_384"))
        boundedBinary = work / "verify-bounds"
        boundedSources = [str(reducedReader) if source == app_source_path(
            "EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift"
        ) else str(root / source) for source in sources]
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *boundedSources, str(stores), "-o", str(boundedBinary),
        ], check=True, timeout=120)
        subprocess.run([str(boundedBinary), str(scratch), "bounds"], check=True, timeout=30)
    print("PASS: production recovery storage, isolated files and fresh-process authority; no native operations or app stores")


if __name__ == "__main__":
    main()
