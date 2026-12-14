#!/usr/bin/env python3
"""Exercise the actual passive Support Snapshot readiness formatter."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
support = (ROOT / app_source_path("classes/EagleSupportSnapshot.swift")).read_text()
diagnostic = (ROOT / app_source_path("classes/EaglePrepareDiagnostics.swift")).read_text()
method = declaration(support, "    static func runtimeText(")
assert "EagleSupportSnapshot.runtimeText(\n                manager: accessManager," in support
assert "EagleSupportSnapshot.runtimeText(manager: .shared, version: os, simulator: isSimulator)" in diagnostic
assert "prepareFreshRemoteCall" not in method and "eagle_set_aura_studio" not in method

swift = "\n".join((
    "import Foundation",
    (ROOT / app_source_path("EagleCore/Features/EagleSpringBoardEffectIdentity.swift")).read_text(),
    r'''
@MainActor final class EagleAccessManager {
    var dsrunning = false
    var dsready = false
    var dsfailed = false
    var dsattempted = false
    var hasOffsets = false
    var sbxready = false
    var rcready = false
    var rcSafetyLocked = false
}
enum EagleSupportSnapshot {
''',
    method,
    r'''
}

let ios18 = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
let ios26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
let manager = EagleAccessManager()
let initial = EagleSupportSnapshot.runtimeText(manager: manager, version: ios26, simulator: false)
precondition(initial.contains("Prepare stage: not attempted in this app session"))
precondition(initial.contains("Dock/Island effect: blocked by Dock/Island renderer gate"))
precondition(initial.contains("SpringBoard session ready (app flag): false"))
manager.dsattempted = true
manager.dsfailed = true
manager.hasOffsets = true
let failedWithCachedOffsets = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false
)
precondition(failedWithCachedOffsets.contains("Prepare stage: failed"))
precondition(failedWithCachedOffsets.contains("Kernel offset data present (app flag): true"))
manager.hasOffsets = false
manager.dsfailed = false
manager.dsrunning = true
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios26, simulator: false)
    .contains("Prepare stage: running"))
manager.dsrunning = false
manager.dsready = true
manager.hasOffsets = true
manager.sbxready = true
manager.rcready = true
manager.rcSafetyLocked = true
let prepared = EagleSupportSnapshot.runtimeText(manager: manager, version: ios26, simulator: false)
precondition(prepared.contains("Prepare stage: ready"))
precondition(prepared.contains("Kernel offset data present (app flag): true"))
precondition(prepared.contains("Sandbox ready (app flag): true"))
precondition(prepared.contains("SpringBoard session ready (app flag): true"))
precondition(prepared.contains("Remote call safety locked: true"))
precondition(prepared.contains("Dock/Island effect: blocked by Dock/Island renderer gate"))
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios18, simulator: false)
    .contains("Dock/Island effect: version admitted; effect not checked"))
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios18, simulator: true)
    .contains("Dock/Island effect: blocked [simulator]"))
print("PASS: passive readiness distinguishes Prepare, session safety and renderer admission")
''',
))

with tempfile.TemporaryDirectory(prefix="eagle-ios26-passive-") as directory:
    path = Path(directory) / "main.swift"
    binary = Path(directory) / "verify"
    path.write_text(swift)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", str(path), "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=60)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=20)
