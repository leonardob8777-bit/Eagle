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
model_source = (root / app_source_path("EagleCore/Media/EagleCustomMediaModels.swift")).read_text()
island_source = (root / app_source_path("EagleAdapters/Access/EagleIslandGalleryExecutor.swift")).read_text()
dock_source = (root / app_source_path("EagleAdapters/Access/EagleDockGalleryExecutor.swift")).read_text()
scene_method = declaration(scene_source, "    private func persistVerified(")
delete_guard = declaration(view_source, "    private func mustRestoreBeforeDeleting(")
aura_consume = declaration(aura_source, "    func consume(")
mark_verified = declaration(model_source, "    static func markVerified(")
island_clear = declaration(island_source, "    private func clearVerifiedIsland(")
dock_clear = declaration(dock_source, "    private func clearVerifiedDock(")

assert scene_method.count("EagleCustomMediaActiveIdentity.retireVerifiedReplacement(") == 1
assert "flags: target.nativeFlag, defaults: defaults" in scene_method
assert aura_consume.count("EagleCustomMediaActiveIdentity.retireVerifiedReplacement(") == 3
assert "writeRemoved(readRemoved() | step.flag)\n            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: step.flag)" in aura_consume
assert "writeNewlyApplied(readNewlyApplied() | islandFlag)\n            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: islandFlag)" in aura_consume
assert "writeNewlyApplied(readNewlyApplied() | step.flag)\n        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: step.flag)" in aura_consume
assert "retireVerifiedReplacement" not in declaration(scene_source, "    private func clearVerifiedBadge(")
assert mark_verified.index("defaults.set(Int(springBoardPID), forKey: keys.pid)") < mark_verified.index("defaults.set(id.uuidString, forKey: keys.id)")
assert "EagleCustomMediaActiveIdentity.protectedPID(for: surface, defaults: defaults)" in delete_guard
for source, clear, method, flag in [
    (island_source, island_clear, "Island", "islandFlag"),
    (dock_source, dock_clear, "Dock", "dockFlag"),
]:
    assert source.count("EagleCustomMediaActiveIdentity.markVerified(") == 1, f"{method}: custom Apply must write a receipt"
    assert f"if springBoardPID != nil {{\n            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: {flag}, defaults: defaults)" in clear, f"{method}: uncertain failure must retain receipt"
    assert f"clearVerified{method}()" in source and f"clearVerified{method}(springBoardPID: response.springBoardPID)" in source
assert island_source.count("EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: islandFlag, defaults: defaults)") == 2
dock_persist = dock_source[dock_source.index("    private func persistVerified("):dock_source.index("    private func clearVerifiedDock(")]
assert dock_persist.count("EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: dockFlag, defaults: defaults)") == 2, "Dock built-in and remote Apply must retire imported media"

scene_method = scene_method.replace("private func persistVerified(", "func persistVerified(", 1)
scene_method = scene_method.replace("EagleSceneAuraProfile", "FixtureProfile")
scene_method = scene_method.replace("EagleSceneAuraTarget", "FixtureTarget")
scene_method = scene_method.replace("UserDefaults.standard", "fixtureDefaults")
delete_guard = delete_guard.replace("private func mustRestoreBeforeDeleting(", "func mustRestoreBeforeDeleting(", 1)
delete_guard = delete_guard.replace("UserDefaults.standard", "fixtureDefaults")
island_clear = island_clear.replace("private func clearVerifiedIsland(", "func clearVerifiedIsland(", 1)
island_clear = island_clear.replace("UserDefaults.standard", "fixtureDefaults")
dock_clear = dock_clear.replace("private func clearVerifiedDock(", "func clearVerifiedDock(", 1)
dock_clear = dock_clear.replace("UserDefaults.standard", "fixtureDefaults")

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

@MainActor final class GalleryClearFixture {
    let supportedFlags: UInt32 = 1 | (1 << 5)
    let islandFlag: UInt32 = 1
    let dockFlag: UInt32 = 1 << 5
''' + island_clear + '''
''' + dock_clear + '''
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
        let clears = GalleryClearFixture()
        func armBoth() {
            EagleCustomMediaActiveIdentity.markVerified(id: island.id, surface: .island,
                                                        springBoardPID: 321, defaults: defaults)
            EagleCustomMediaActiveIdentity.markVerified(id: dock.id, surface: .dock,
                                                        springBoardPID: 321, defaults: defaults)
            defaults.set(33, forKey: "eagle.auraStudio.activeFlags")
            defaults.set(321, forKey: "eagle.auraStudio.activeSpringBoardPID")
        }
        armBoth()
        precondition(defaults.integer(forKey: "eagle.customMedia.activeIslandSpringBoardPID") == 321)
        precondition(defaults.integer(forKey: "eagle.customMedia.activeDockSpringBoardPID") == 321)
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        defaults.set(0, forKey: "eagle.auraStudio.activeFlags")
        defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        fixturePID = 0
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        fixturePID = 322
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))
        fixturePID = 321
        armBoth()

        // Failed Gallery Apply/Restore clears the badge but cannot retire a
        // custom-media receipt. Confirmed Restore retires only that surface.
        clears.clearVerifiedIsland()
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(defaults.string(forKey: islandGate.activeKey) == island.id.uuidString)
        precondition(defaults.integer(forKey: "eagle.customMedia.activeIslandSpringBoardPID") == 321)
        clears.clearVerifiedDock()
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        precondition(defaults.string(forKey: dockGate.activeKey) == dock.id.uuidString)
        armBoth()
        clears.clearVerifiedIsland(springBoardPID: 321)
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        precondition(defaults.object(forKey: "eagle.customMedia.activeIslandSpringBoardPID") == nil)
        armBoth()
        clears.clearVerifiedDock(springBoardPID: 321)
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))
        precondition(defaults.object(forKey: "eagle.customMedia.activeDockSpringBoardPID") == nil)
        armBoth()

        // A verified Scene Island replacement releases only the Island asset.
        SceneFixture().persistVerified(profile: FixtureProfile(), target: .island,
                                      springBoardPID: 321)
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        precondition(defaults.string(forKey: dockGate.activeKey) == dock.id.uuidString)
        precondition(defaults.object(forKey: "eagle.customMedia.activeIslandSpringBoardPID") == nil)
        precondition(defaults.integer(forKey: "eagle.customMedia.activeDockSpringBoardPID") == 321)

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
        precondition(defaults.object(forKey: "eagle.customMedia.activeDockSpringBoardPID") == nil)

        // Aura Studio's verified Apply/Restore masks use the same scoped helper.
        armBoth()
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: 1, defaults: defaults)
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        armBoth()
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: 1 << 5, defaults: defaults)
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))

        // Legacy installs have an ID and only the shared PID. Unknown shared
        // PID blocks Delete; a positive new SpringBoard PID releases it.
        armBoth()
        defaults.removeObject(forKey: "eagle.customMedia.activeIslandSpringBoardPID")
        defaults.removeObject(forKey: "eagle.customMedia.activeDockSpringBoardPID")
        fixturePID = 321
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
        fixturePID = 322
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(dockGate.mustRestoreBeforeDeleting(dock))
        defaults.set(321, forKey: "eagle.auraStudio.activeSpringBoardPID")
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(!dockGate.mustRestoreBeforeDeleting(dock))

        // Simulate interruption between PID and ID writes of a new custom
        // Apply. A retained old ID cannot be deleted on the current process.
        armBoth()
        defaults.set(456, forKey: "eagle.customMedia.activeIslandSpringBoardPID")
        defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
        fixturePID = 456
        precondition(islandGate.mustRestoreBeforeDeleting(island))
        precondition(defaults.string(forKey: islandGate.activeKey) == island.id.uuidString)
        let newAsset = EagleCustomMediaAsset(id: UUID(), surface: .island, format: .jpeg,
            pixelWidth: 100, pixelHeight: 100, byteCount: 100, duration: nil,
            createdAt: Date(), edit: .init())
        precondition(!islandGate.mustRestoreBeforeDeleting(newAsset))
        EagleCustomMediaActiveIdentity.markVerified(id: newAsset.id, surface: .island,
                                                    springBoardPID: 456, defaults: defaults)
        precondition(!islandGate.mustRestoreBeforeDeleting(island))
        precondition(islandGate.mustRestoreBeforeDeleting(newAsset))
        print("PASS: Gallery/Aura/Scene receipts survive uncertain state, retire by verified surface, support legacy and respring")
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
