#!/usr/bin/env python3
"""Exercise identity transfer and crash recovery using real private test homes."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sources = [
    "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift",
    "EagleSources/EagleCore/Archives/EagleZIPArchive.swift",
    "EagleSources/EagleCore/Migration/EagleMigrationArchive.swift",
    "EagleSources/EagleCore/Migration/EagleMigrationDataPolicy.swift",
    "EagleSources/EagleCore/Migration/EagleIdentityMigrationService.swift",
    "scripts/verify_eagle_identity_migration.swift",
]
with tempfile.TemporaryDirectory(prefix="eagle-identity-check-") as directory:
    binary = Path(directory) / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(ROOT / path) for path in sources], "-lz", "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=120)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=120)

app = (ROOT / "EagleSources/EagleApp.swift").read_text()
assert "WindowGroup { EagleIdentityStartupView(scenePhase: appScenePhase) }" in app
assert app.count("@Environment(\\.scenePhase)") == 1
assert "EagleRuntimeRoot(scenephase: scenePhase)" in app
assert "private static var didBootstrap = false" in app
assert app.index("Self.didBootstrap = true") < app.index("method_exchangeImplementations(")
assert "private struct EagleRuntimeRoot: View" in app
gate = app[app.index("private struct EagleIdentityStartupView"):app.index("private struct EagleRuntimeRoot")]
assert "recoverInterruptedImport()" in gate and "ready = service.setupComplete" in gate
assert "EagleAccessManager" not in gate and "EagleStyleRecoveryStorage" not in gate
print("PASS: startup migration gate precedes feature storage initialization")
