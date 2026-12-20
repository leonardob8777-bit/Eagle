#!/usr/bin/env python3
"""Exercise the actual Scene access gate across renderer, channel, and Prepare states."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
view = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()
executor = (ROOT / app_source_path("classes/EagleSceneAuraExecutor.swift")).read_text()
gate = declaration(view, "    private func hasRequiredAccess(for scene: EagleScene)")
availability = declaration(view, "    private func auraCanAttempt(")
queued = declaration(view, "    private func queuedResult(")
queue = declaration(view, "    private func queuePending(_ scene: EagleScene,")
assert "results: components.map { queuedResult(for: $0, in: scene, version: version) }" in queue
start = executor.index("    func apply(\n        _ profile: EagleSceneAuraProfile,")
preflight = executor[start:executor.index("        let operationID =", start)]
checks = (
    "guard EagleSpringBoardEffectIdentity.supportsRenderer(\n            version,",
    "guard EagleFeaturePolicy.allowsSceneAura(",
    "guard EagleDynamicIslandCompatibility.current.canAttemptLiveIslandAura else",
    "guard manager.dsready else",
)
positions = [preflight.index(check) for check in checks]
assert positions == sorted(positions), "Scene Aura requested Prepare before a permanent skip"
assert preflight.count(".skipped,") >= 3 and preflight.count(".pending,") == 1
assert "prepareFreshRemoteCall" not in preflight

fixture = r'''
import Foundation

enum EagleSceneAuraTarget { case island, dock }

@MainActor final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var dsready = false
    var sbxready = false
}

@MainActor struct EagleDynamicIslandCompatibility {
    static var islandAvailable = true
    static var machine = "iPhone15,2"
    static var current: Self { .init() }
    var canAttemptLiveIslandAura: Bool { Self.islandAvailable }
    var modelIdentifier: String { Self.machine }
}
func devicemachine() -> String { EagleDynamicIslandCompatibility.machine }

struct EagleScene {
    var selectedPartCount = 0
    var dockCapacity: Int? = nil
    var iconThemeNames: [String] = []
    var iconShapeRaw: String? = nil
    var islandAura: EagleSceneAuraProfile? = nil
    var dockAura: EagleSceneAuraProfile? = nil
}

@MainActor struct Gate {
    let testVersion: OperatingSystemVersion
/* EXACT_GATE */
/* EXACT_AVAILABILITY */
/* EXACT_QUEUED */
    func requiresNoPrepare(_ scene: EagleScene) -> Bool {
        hasRequiredAccess(for: scene)
    }
    func queuedState(_ component: EagleSceneComponent, in scene: EagleScene) -> EagleSceneResultState {
        queuedResult(for: component, in: scene, version: testVersion).state
    }
    func queuedDetail(_ component: EagleSceneComponent, in scene: EagleScene) -> String {
        queuedResult(for: component, in: scene, version: testVersion).detail
    }
}

@main struct Checks {
    @MainActor static func main() {
        let access = EagleAccessManager.shared
        let priorChannel = UserDefaults.standard.object(forKey: EagleReleaseChannel.storageKey)
        defer {
            if let priorChannel {
                UserDefaults.standard.set(priorChannel, forKey: EagleReleaseChannel.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: EagleReleaseChannel.storageKey)
            }
        }
        let ios17 = Gate(testVersion: .init(majorVersion: 17, minorVersion: 7, patchVersion: 0))
        let ios16 = Gate(testVersion: .init(majorVersion: 16, minorVersion: 6, patchVersion: 0))
        let ios18 = Gate(testVersion: .init(majorVersion: 18, minorVersion: 6, patchVersion: 2))
        let ios26 = Gate(testVersion: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        let ios2601 = Gate(testVersion: .init(majorVersion: 26, minorVersion: 0, patchVersion: 1))
        let ios2602 = Gate(testVersion: .init(majorVersion: 26, minorVersion: 0, patchVersion: 2))
        let ios261 = Gate(testVersion: .init(majorVersion: 26, minorVersion: 1, patchVersion: 0))
        let glow = EagleSceneAuraProfile(mode: .glow, red: 1, green: 2, blue: 3)
        let tint = EagleSceneAuraProfile(mode: .tint, red: 1, green: 2, blue: 3)
        let dock = EagleScene(dockAura: glow)
        let island = EagleScene(islandAura: glow)
        let mixedLayout = EagleScene(dockCapacity: 4, dockAura: glow)
        let mixedStyle = EagleScene(selectedPartCount: 1, dockAura: glow)

        EagleFeaturePolicy.persist(.beta)
        precondition(!ios16.requiresNoPrepare(dock), "iOS 16 iPhone Dock candidate waits for Prepare")
        precondition(!ios16.requiresNoPrepare(island), "iOS 16 iPhone 14 Pro Island candidate waits for Prepare")
        precondition(ios16.queuedState(.dockAura, in: dock) == .pending)
        precondition(ios16.queuedState(.islandAura, in: island) == .pending)
        EagleDynamicIslandCompatibility.machine = "iPhone14,5"
        precondition(!ios16.requiresNoPrepare(dock), "iOS 16 non-Pro iPhone Dock still waits for Prepare")
        precondition(ios16.requiresNoPrepare(island), "iOS 16 non-Pro Island is unavailable")
        precondition(ios16.queuedState(.islandAura, in: island) == .pending)
        precondition(ios16.queuedDetail(.islandAura, in: island).contains("recheck Aura eligibility"))
        EagleDynamicIslandCompatibility.machine = "iPhone15,2"
        precondition(!ios26.requiresNoPrepare(dock), "iOS 26 Dock Aura requires Prepare")
        precondition(!ios26.requiresNoPrepare(island), "iOS 26 Island Aura requires Prepare")
        precondition(!ios2601.requiresNoPrepare(dock), "iOS 26.0.1 Dock Aura requires Prepare")
        precondition(ios2602.requiresNoPrepare(dock), "iOS 26.0.2 is outside this renderer candidate")
        precondition(ios261.requiresNoPrepare(dock), "iOS 26.1 is outside this renderer candidate")
        precondition(!ios26.requiresNoPrepare(mixedLayout), "Dock layout retains its own Prepare requirement")
        precondition(!ios26.requiresNoPrepare(mixedStyle), "Style retains its sandbox requirement")
        precondition(ios26.queuedState(.dockAura, in: mixedStyle) == .pending &&
                     ios26.queuedState(.passcode, in: mixedStyle) == .pending,
                     "Mixed Scene must keep both components pending while eligibility is rechecked")
        precondition(ios26.queuedDetail(.dockAura, in: mixedStyle).contains("Waiting for one explicit Prepare attempt"),
                     "Admitted iOS 26 Aura waits for an explicit Prepare attempt")
        precondition(ios26.queuedState(.dockAura, in: mixedLayout) == .pending &&
                     ios26.queuedState(.dockLayout, in: mixedLayout) == .pending,
                     "Mixed Scene must keep Dock layout pending without declaring Aura applied")
        access.sbxready = true
        precondition(!ios26.requiresNoPrepare(mixedStyle), "Admitted Aura still needs Prepare after Style access")
        access.sbxready = false

        precondition(!ios17.requiresNoPrepare(dock), "iOS 17 Aura still requires Prepare")
        precondition(ios17.queuedState(.dockAura, in: dock) == .pending)
        precondition(!ios18.requiresNoPrepare(dock), "Supported Aura still requires Prepare")
        precondition(ios18.queuedState(.dockAura, in: dock) == .pending,
                     "Supported Aura can wait for Prepare")
        access.dsready = true
        precondition(ios17.requiresNoPrepare(dock), "Prepare admits iOS 17 Aura")
        precondition(ios18.requiresNoPrepare(dock), "Prepare admits supported Aura")
        precondition(ios26.requiresNoPrepare(dock), "Prepare admits iOS 26 Dock Aura candidate")
        access.dsready = false
        EagleDynamicIslandCompatibility.islandAvailable = false
        precondition(ios18.requiresNoPrepare(island), "Missing Island host must skip without Prepare")
        precondition(ios18.queuedDetail(.islandAura, in: island).contains("recheck Aura eligibility"))
        EagleDynamicIslandCompatibility.islandAvailable = true
        precondition(!ios18.requiresNoPrepare(island), "Island host requires Prepare")

        let islandTint = EagleScene(islandAura: tint)
        precondition(ios18.requiresNoPrepare(islandTint), "Aura-only unavailable channel must skip without Prepare")
        let mixedTint = EagleScene(selectedPartCount: 1, islandAura: tint)
        precondition(!ios18.requiresNoPrepare(mixedTint), "Mixed Scene must queue for Style in Advanced")
        let queuedBeforeChannelChange = ios18.queuedDetail(.islandAura, in: mixedTint)
        precondition(ios18.queuedState(.islandAura, in: mixedTint) == .pending &&
                     ios18.queuedState(.passcode, in: mixedTint) == .pending &&
                     queuedBeforeChannelChange.contains("recheck Aura eligibility"),
                     "Queued Aura must disclose that channel eligibility may change")
        EagleFeaturePolicy.persist(.experimental)
        precondition(!ios18.requiresNoPrepare(islandTint), "Allowed Tint requires Prepare")
        access.sbxready = true
        precondition(!ios18.requiresNoPrepare(mixedTint), "Style access alone must not admit newly eligible Tint")
        access.dsready = true
        precondition(ios18.requiresNoPrepare(mixedTint), "Both access gates admit mixed Scene after channel switch")
        precondition(queuedBeforeChannelChange.contains("recheck Aura eligibility"),
                     "Saved pending report must remain truthful after Advanced to Laboratory switch")
        print("PASS: iOS 16/17/18 and 26.0/.0.1 Aura require Prepare when admitted; 26.0.2/26.1 skip; mixed Scenes retain access and channel recheck")
    }
}
'''.replace("/* EXACT_GATE */", gate.replace(
    "ProcessInfo.processInfo.operatingSystemVersion", "testVersion"
)).replace("/* EXACT_AVAILABILITY */", availability).replace("/* EXACT_QUEUED */", queued)

with tempfile.TemporaryDirectory(prefix="eagle-scene-aura-pending-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(fixture)
    binary = work / "check"
    paths = [
        "EagleCore/Localization/EagleLocalization.swift",
        "EagleCore/Features/EagleReleaseChannelPolicy.swift",
        "EagleCore/Features/EagleSpringBoardEffectIdentity.swift",
        "classes/EagleSceneModel.swift",
        "config/EagleFeaturePolicy.swift",
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(ROOT / app_source_path(path)) for path in paths],
        str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
