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
factory = declaration(support, "    static func effectPresentation(")
assert "EagleSupportSnapshot.runtimeText(\n                manager: accessManager," in support
assert "EagleSupportSnapshot.runtimeText(manager: .shared, version: os, simulator: isSimulator, modelIdentifier: devicemachine())" in diagnostic
assert "prepareFreshRemoteCall" not in method and "eagle_set_aura_studio" not in method
assert "prepareFreshRemoteCall" not in factory and "lk_sb_open" not in factory
assert "Lara SpringBoard renderer not implemented" not in support
assert support.count("effects.diagnosticText(for: effects.dock)") == 2
assert support.count("effects.diagnosticText(for: effects.island)") == 2

swift = "\n".join((
    "import Foundation",
    (ROOT / app_source_path("funcs/isunsupported.swift")).read_text(),
    (ROOT / app_source_path("EagleCore/Features/EagleSpringBoardEffectIdentity.swift")).read_text(),
    (ROOT / app_source_path("EagleCore/Features/EagleCompatibilityFeatures.swift")).read_text(),
    (ROOT / app_source_path("EagleCore/Features/EagleSpringBoardEffectPresentation.swift")).read_text(),
    (ROOT / app_source_path("EagleCore/Access/EagleAccessRoute.swift")).read_text(),
    (ROOT / app_source_path("classes/EagleDynamicIslandCompatibility.swift")).read_text(),
    r'''
nonisolated protocol EaglePrepareEngine {}
nonisolated protocol EagleSpringBoardAuraAccess {}
nonisolated struct LegacyEngine: EaglePrepareEngine {}
nonisolated struct PreparedRenderer: EaglePrepareEngine, EagleSpringBoardAuraAccess {}
nonisolated enum EagleAccessComposition {
    @MainActor static var forcedRoute: EagleAccessRoute?
    @MainActor static func select(for context: EagleAccessContext) -> EagleAccessRoute? {
        if let forcedRoute { return forcedRoute }
        return context.version.majorVersion == 27 ? nil :
            EagleAccessRoute(engineID: "darksword", scope: .fullPrepare)
    }
}
nonisolated enum EaglePrepareEngineRegistry {
    static func make(for route: EagleAccessRoute) -> (any EaglePrepareEngine)? {
        guard route.scope == .fullPrepare else { return nil }
        if route.engineID == "lara" { return PreparedRenderer() }
        return route.engineID == "darksword" ? LegacyEngine() : nil
    }
}
nonisolated struct EagleTerminusProfile {
    static func resolve(for context: EagleAccessContext) -> EagleTerminusProfile? { nil }
}
nonisolated struct EagleProviderFeatureAdmission {
    let canStartFullPrepare: Bool
    static func assess(context: EagleAccessContext, route: EagleAccessRoute?, fullPrepareBackendRegistered: Bool) -> Self {
        Self(canStartFullPrepare: route?.scope == .fullPrepare && fullPrepareBackendRegistered)
    }
}
@MainActor final class EaglePrepareAvailability {
    static let shared = EaglePrepareAvailability()
    var isChecking = false
    var canRetryMetadata = false
}
@MainActor final class EagleAccessManager {
    var dsrunning = false
    var dsready = false
    var dsfailed = false
    var dsattempted = false
    var hasOffsets = false
    var vfsready = false
    var sbxready = false
    var rcready = false
    var rcSafetyLocked = false
    var preparedEngineIdentifier: String? = "darksword"
    var preparedSpringBoardAuraAccess: (any EagleSpringBoardAuraAccess)?
}
enum EagleSupportSnapshot {
    static func sysctlString(_ name: String) -> String? { "24A446" }
    static func accessRouteText(version: OperatingSystemVersion, machine: String, systemBuild: String?) -> String { "fixture" }
    static func terminusIslandEvidence(version: OperatingSystemVersion, machine: String, systemBuild: String?, hardware: EagleDynamicIslandCompatibility.Availability) -> String? { nil }
''',
    factory,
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
    manager: manager, version: ios26, simulator: false, support: allowed, modelIdentifier: "iPhone17,1")
precondition(initial.contains("Prepare stage: not attempted in this app session"))
precondition(initial.contains("Dock effect: renderer route available; requires Prepare"))
precondition(initial.contains("Island effect: renderer route available; requires Prepare"))
precondition(initial.contains("SpringBoard session ready (app flag): false"))
for (blocked, model) in [(mieIPhone, "iPhone18,1"), (mieIPad, "iPad17,1")] {
    precondition(!blocked.allowsPrepare)
    let text = EagleSupportSnapshot.runtimeText(
        manager: manager, version: ios26, simulator: false, support: blocked, modelIdentifier: model)
    precondition(text.contains("Dock effect: blocked [Prepare admission]"))
    precondition(text.contains(model.hasPrefix("iPad") ? "Island effect: blocked [Island hardware absent]" : "Island effect: blocked [Prepare admission]"))
    precondition(!text.contains("prepared access available"))
}
precondition(EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowedIPad, modelIdentifier: "iPad16,3")
    .contains("Dock effect: renderer route available; requires Prepare"))
precondition(possibleIOS16.allowsPrepare)
let dockOnly16 = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios16, simulator: false,
    support: possibleIOS16, modelIdentifier: "iPhone14,2")
precondition(dockOnly16.contains(
    "Dock effect: renderer route available; requires Prepare"))
precondition(dockOnly16.contains("Island effect: blocked [Island hardware absent]"))
let islandAndDock16 = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios16, simulator: false,
    support: possibleIOS16, modelIdentifier: "iPhone15,2")
precondition(islandAndDock16.contains(
    "Island effect: renderer route available; requires Prepare"))
precondition(islandAndDock16.contains(
    "Dock effect: renderer route available; requires Prepare"))
precondition(!blockedIOS2602.allowsPrepare)
precondition(EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios2602, simulator: false, support: blockedIOS2602, modelIdentifier: "iPhone17,1")
    .contains("Dock effect: blocked [no admitted renderer for selected access]"))
manager.dsattempted = true
manager.dsfailed = true
manager.hasOffsets = true
let failedWithCachedOffsets = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowed, modelIdentifier: "iPhone17,1"
)
precondition(failedWithCachedOffsets.contains("Prepare stage: failed"))
precondition(failedWithCachedOffsets.contains("Kernel offset data present (app flag): true"))
manager.hasOffsets = false
manager.dsfailed = false
manager.dsrunning = true
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios26, simulator: false, support: allowed, modelIdentifier: "iPhone17,1")
    .contains("Prepare stage: running"))
manager.dsrunning = false
manager.dsready = true
manager.hasOffsets = true
manager.sbxready = true
manager.vfsready = true
manager.rcready = true
manager.rcSafetyLocked = true
let prepared = EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: allowed, modelIdentifier: "iPhone17,1")
precondition(prepared.contains("Prepare stage: ready"))
precondition(prepared.contains("Kernel offset data present (app flag): true"))
precondition(prepared.contains("Sandbox ready (app flag): true"))
precondition(prepared.contains("SpringBoard session ready (app flag): true"))
precondition(prepared.contains("Remote call safety locked: true"))
precondition(prepared.contains("Dock effect: blocked [remote safety lock]"))
precondition(prepared.contains("Island effect: blocked [remote safety lock]"))
manager.rcSafetyLocked = false
precondition(EagleSupportSnapshot.runtimeText(
    manager: manager, version: ios26, simulator: false, support: mieIPhone, modelIdentifier: "iPhone18,1")
    .contains("Dock effect: blocked [Prepare admission]"))
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios18, simulator: false, support: allowedIOS18, modelIdentifier: "iPhone17,1")
    .contains("Dock effect: prepared access available; live host checked during Apply; visible result unverified"))
precondition(EagleSupportSnapshot.runtimeText(manager: manager, version: ios18, simulator: true, support: allowedIOS18, modelIdentifier: "iPhone17,1")
    .contains("Dock effect: blocked [simulator]"))
print("PASS: original legacy scenarios retain version/hardware admission, prerequisite readiness and safety-lock distinction")

let ios27 = OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1)
precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios27))
EagleAccessComposition.forcedRoute = EagleAccessRoute(engineID: "lara", scope: .fullPrepare)
manager.dsready = false; manager.hasOffsets = false; manager.vfsready = false; manager.sbxready = false
manager.preparedEngineIdentifier = nil
let candidate = EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1")
precondition(candidate.dock == .requiresPrepare && candidate.island == .requiresPrepare && candidate.aura == .requiresPrepare)
manager.dsready = true; manager.hasOffsets = true; manager.vfsready = true; manager.sbxready = true
manager.preparedEngineIdentifier = "lara"; manager.preparedSpringBoardAuraAccess = PreparedRenderer()
let readyLara = EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1")
precondition(readyLara.dock == .checksRequired && readyLara.island == .checksRequired && readyLara.aura == .checksRequired)
var readyDashboard = EagleCompatibilityFeatures(
    prepareAllowed: true, effectsReady: true,
    dockEffectsSupportedOS: false, islandEffectsSupportedOS: false,
    passcodeReady: false, walletMutationReady: false, canApplyIslandOnDevice: true,
    experimentalWallpapers: false, wallpaperExperimentPaused: false,
    canAttemptWallpaperInstallation: false)
readyDashboard.dockPresentation = readyLara.dock
readyDashboard.islandPresentation = readyLara.island
readyDashboard.auraPresentation = readyLara.aura
precondition(readyDashboard.dockEffects == .checksRequired && readyDashboard.islandEffects == .checksRequired && readyDashboard.auraStudio == .checksRequired)
readyDashboard.islandHardwareAbsent = true
precondition(readyDashboard.islandEffects == .islandUnavailable)
let actualReport146 = EagleSupportSnapshot.runtimeText(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1")
precondition(actualReport146.contains("Prepared engine (app flag): lara"))
precondition(actualReport146.contains("Dock effect: prepared access available") && actualReport146.contains("Island effect: prepared access available"))
precondition(!actualReport146.contains("not implemented"))
manager.rcSafetyLocked = true
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1").dock == .safetyLocked)
manager.rcSafetyLocked = false
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,5").island == .islandUnavailable)
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone99,1").island == .islandHardwareUnverified)
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: true, modelIdentifier: "iPhone17,1").dock == .prepareUnavailable)
manager.preparedSpringBoardAuraAccess = nil; manager.dsready = false
EagleAccessComposition.forcedRoute = nil
EaglePrepareAvailability.shared.isChecking = true
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1").dock == .checkingCompatibility)
EaglePrepareAvailability.shared.isChecking = false; EaglePrepareAvailability.shared.canRetryMetadata = true
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1").dock == .compatibilityUnverified)
EaglePrepareAvailability.shared.canRetryMetadata = false
EagleAccessComposition.forcedRoute = EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly)
precondition(EagleSupportSnapshot.effectPresentation(manager: manager, version: ios27, simulator: false, modelIdentifier: "iPhone17,1").dock == .nativeIntegrationPending)
print("PASS: actual factory/report matches ready Lara146 despite legacyfalse; cold/checking/fetchfailed, prePrepare, safety, absent/unknown Island and simulator remain honest")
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
