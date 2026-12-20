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
assert "EagleSupportSnapshot.runtimeText(manager: .shared, version: os, simulator: isSimulator, modelIdentifier: devicemachine())" in diagnostic
assert "prepareFreshRemoteCall" not in method and "eagle_set_aura_studio" not in method

swift = "\n".join((
    "import Foundation",
    (ROOT / app_source_path("funcs/isunsupported.swift")).read_text(),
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

let ios16 = OperatingSystemVersion(majorVersion: 16, minorVersion: 7, patchVersion: 2)
let ios18 = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
let ios26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
let ios2602 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 2)
let allowed = eagleSupportAssessment(version: ios26, machine: "iPhone17,1")
let allowedIPad = eagleSupportAssessment(version: ios26, machine: "iPad16,3")
let mieIPhone = eagleSupportAssessment(version: ios26, machine: "iPhone18,1")
let mieIPad = eagleSupportAssessment(version: ios26, machine: "iPad17,1")
let allowedIOS18 = eagleSupportAssessment(version: ios18, machine: "iPhone17,1")
let possibleIOS16 = eagleSupportAssessment(version: ios16, machine: "iPhone14,2")
let blockedIOS2602 = eagleSupportAssessment(version: ios2602, machine: "iPhone17,1")
let manager = EagleAccessManager()
let initial = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowed)
precondition(initial.contains("Prepare stage: not attempted in this app session"))
precondition(initial.contains("Dock effect: version admitted; live host and effect not checked"))
precondition(initial.contains("Island effect: version admitted; live host and effect not checked"))
precondition(initial.contains("SpringBoard session ready (app flag): false"))
for blocked in [mieIPhone, mieIPad] {
    precondition(!blocked.allowsPrepare)
    let text = EagleSupportSnapshot.runtimeText(
        manager: manager, version: ios26, simulator: false, support: blocked)
    precondition(text.contains("Dock effect: blocked [Prepare admission]"))
    precondition(text.contains("Island effect: blocked [Prepare admission]"))
    precondition(!text.contains("version admitted; live host and effect not checked"))
}
precondition(EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowedIPad)
    .contains("Dock effect: version admitted; live host and effect not checked"))
precondition(possibleIOS16.allowsPrepare)
let dockOnly16 = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios16, simulator: false,
    support: possibleIOS16, modelIdentifier: "iPhone14,2")
precondition(dockOnly16.contains(
    "Dock effect: candidate admitted; live host and visible effect not checked"))
precondition(dockOnly16.contains("Island effect: blocked [Island renderer]"))
let islandAndDock16 = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios16, simulator: false,
    support: possibleIOS16, modelIdentifier: "iPhone15,2")
precondition(islandAndDock16.contains(
    "Island effect: candidate admitted; live host and visible effect not checked"))
precondition(islandAndDock16.contains(
    "Dock effect: candidate admitted; live host and visible effect not checked"))
precondition(!blockedIOS2602.allowsPrepare)
precondition(EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios2602, simulator: false, support: blockedIOS2602)
    .contains("Dock effect: blocked [Prepare admission]"))
manager.dsattempted = true
manager.dsfailed = true
manager.hasOffsets = true
let failedWithCachedOffsets = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowed
)
precondition(failedWithCachedOffsets.contains("Prepare stage: failed"))
precondition(failedWithCachedOffsets.contains("Kernel offset data present (app flag): true"))
manager.hasOffsets = false
manager.dsfailed = false
manager.dsrunning = true
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios26, simulator: false, support: allowed)
    .contains("Prepare stage: running"))
manager.dsrunning = false
manager.dsready = true
manager.hasOffsets = true
manager.sbxready = true
manager.rcready = true
manager.rcSafetyLocked = true
let prepared = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowed)
precondition(prepared.contains("Prepare stage: ready"))
precondition(prepared.contains("Kernel offset data present (app flag): true"))
precondition(prepared.contains("Sandbox ready (app flag): true"))
precondition(prepared.contains("SpringBoard session ready (app flag): true"))
precondition(prepared.contains("Remote call safety locked: true"))
precondition(prepared.contains("Dock effect: version admitted; live host and effect not checked"))
precondition(prepared.contains("Island effect: version admitted; live host and effect not checked"))
precondition(EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: mieIPhone)
    .contains("Dock effect: blocked [Prepare admission]"))
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios18, simulator: false, support: allowedIOS18)
    .contains("Dock effect: version admitted; live host and effect not checked"))
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios18, simulator: true, support: allowedIOS18)
    .contains("Dock effect: blocked [simulator]"))
print("PASS: passive readiness distinguishes Prepare, MIE hardware, session safety and renderer admission")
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
