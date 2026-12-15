#!/usr/bin/env python3
"""Exercise active-media deletion after verified Aura/Scene replacement."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
scene_source = (root / app_source_path("classes/EagleSceneAuraExecutor.swift")).read_text()
view_source = (root / app_source_path("views/new/EagleCustomMediaView.swift")).read_text()
aura_source = (root / app_source_path("EagleCore/AuraStudio/EagleAuraStudioResultConsumption.swift")).read_text()
scene_method = declaration(scene_source, "    private func persistVerified(")
delete_guard = declaration(view_source, "    private func mustRestoreBeforeDeleting(")
aura_consume = declaration(aura_source, "    func consume(")

assert scene_method.count("EagleCustomMediaActiveIdentity.retireVerifiedReplacement(") == 1
assert "flags: target.nativeFlag, defaults: defaults" in scene_method
assert aura_consume.count("EagleCustomMediaActiveIdentity.retireVerifiedReplacement(") == 3
assert "writeRemoved(readRemoved() | step.flag)\n            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: step.flag)" in aura_consume
assert "writeNewlyApplied(readNewlyApplied() | islandFlag)\n            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: islandFlag)" in aura_consume
assert "writeNewlyApplied(readNewlyApplied() | step.flag)\n        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: step.flag)" in aura_consume
assert "retireVerifiedReplacement" not in declaration(scene_source, "    private func clearVerifiedBadge(")

scene_method = scene_method.replace("private func persistVerified(", "func persistVerified(", 1)
scene_method = scene_method.replace("EagleSceneAuraProfile", "FixtureProfile")
scene_method = scene_method.replace("EagleSceneAuraTarget", "FixtureTarget")
scene_method = scene_method.replace("UserDefaults.standard", "fixtureDefaults")
delete_guard = delete_guard.replace("private func mustRestoreBeforeDeleting(", "func mustRestoreBeforeDeleting(", 1)
delete_guard = delete_guard.replace("UserDefaults.standard", "fixtureDefaults")

fixture = '''import Foundation

@MainActor let fixtureSuiteName = "test.eagle.media.crossflow." + UUID().uuidString
@MainActor let fixtureDefaults = UserDefaults(suiteName: fixtureSuiteName)!
@MainActor var fixturePID: Int32 = 321
@MainActor func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 { fixturePID }

enum FixtureTarget {
    case island, dock
    var nativeFlag: UInt32 { self == .island ? 1 : (1 << 5) }
}
enum FixtureMode: Int { case glow = 1 }
struct FixtureProfile {
    let mode: FixtureMode = .glow
    let red = 12, green = 34, blue = 56
}

@MainActor final class SceneFixture {
    let supportedNativeFlags: UInt32 = 1 | (1 << 5)
''' + scene_method + '''
}

@MainActor final class MediaDeleteFixture {
    let surface: EagleCustomMediaSurface
    var activeKey: String {
        surface == .island ? "eagle.customMedia.activeIslandID" : "eagle.customMedia.activeDockID"
    }
    init(_ surface: EagleCustomMediaSurface) { self.surface = surface }
''' + delete_guard + '''
}

@main enum Checks {
    @MainActor static func main() {
        let defaults = fixtureDefaults
        defer { defaults.removePersistentDomain(forName: fixtureSuiteName) }
        let island = EagleCustomMediaAsset(id: UUID(), surface: .island, format: .jpeg,
            pixelWidth: 100, pixelHeight: 100, byteCount: 100, duration: nil,
            createdAt: Date(), edit: .init())
        let dock = EagleCustomMediaAsset(id: UUID(), surface: .dock, format: .jpeg,
            pixelWidth: 100, pixelHeight: 100, byteCount: 100, duration: nil,
            createdAt: Date(), edit: .init())
        let islandGate = MediaDeleteFixture(.island)
        let dockGate = MediaDeleteFixture(.dock)
        func armBoth() {
            defaults.set(island.id.uuidString, forKey: islandGate.activeKey)
            defaults.set(dock.id.uuidString, forKey: dockGate.activeKey)
            defaults.set(33, forKey: "eagle.auraStudio.activeFlags")
            defaults.set(321, forKey: "eagle.auraStudio.activeSpringBoardPID")
        }
        armBoth()
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        defaults.set(0, forKey: "eagle.auraStudio.activeFlags")
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        fixturePID = 0
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        fixturePID = 322
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))
        fixturePID = 321
        defaults.set(33, forKey: "eagle.auraStudio.activeFlags")

        // A verified Scene Island replacement releases only the Island asset.
        SceneFixture().persistVerified(profile: FixtureProfile(), target: .island,
                                      springBoardPID: 321)
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        precondition(defaults.string(forKey: dockGate.activeKey) == dock.id.uuidString)

        // An uncertain result cannot retire either recovery marker.
        armBoth()
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: 0, defaults: defaults)
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))

        // A verified Scene Dock replacement keeps the Island asset protected.
        SceneFixture().persistVerified(profile: FixtureProfile(), target: .dock,
                                      springBoardPID: 321)
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))

        // Aura Studio's verified Apply/Restore masks use the same scoped helper.
        armBoth()
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: 1, defaults: defaults)
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        armBoth()
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: 1 << 5, defaults: defaults)
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))
        print("PASS: verified Scene/Aura replacement releases only its media; uncertain state remains protected")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-media-crossflow-") as scratch:
    source = Path(scratch) / "Crossflow.swift"
    binary = Path(scratch) / "check"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "6", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("classes/EagleStoredThemeValues.swift")),
        str(root / app_source_path("EagleCore/Features/EagleSpringBoardEffectIdentity.swift")),
        str(root / app_source_path("EagleCore/Media/EagleCustomMediaModels.swift")),
        str(source), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
