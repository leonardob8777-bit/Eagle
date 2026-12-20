#!/usr/bin/env python3
"""Exercise the production media-delete guard without a device or native call."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/new/EagleCustomMediaView.swift")).read_text()
delete_method = declaration(view, "    private func deleteSelected()")
assert "guard !mustRestoreBeforeDeleting(asset) else" in delete_method
badge = declaration(view, "    private func isVerifiedActive(")
guard = declaration(view, "    private func mustRestoreBeforeDeleting(")
assert "EagleSpringBoardEffectIdentity.isCurrent(" in badge
assert "surface: surface == .island ? .island : .dock" in badge
assert "modelIdentifier: devicemachine()" in badge
assert "supportsRenderer" not in guard
assert badge.count("ProcessInfo.processInfo.operatingSystemVersion") == 1
version = "ProcessInfo.processInfo.operatingSystemVersion"
methods = (badge + "\n" + guard).replace(version, "testVersion")
methods = methods.replace("UserDefaults.standard", "fixtureDefaults")
methods = methods.replace("private func isVerifiedActive(", "func isVerifiedActive(", 1)
methods = methods.replace("private func mustRestoreBeforeDeleting(", "func mustRestoreBeforeDeleting(", 1)

fixture = '''import Foundation

@MainActor let fixtureSuiteName = "test.eagle.media.delete." + UUID().uuidString
@MainActor let fixtureDefaults = UserDefaults(suiteName: fixtureSuiteName)!
@MainActor var fixturePID: Int32 = 0
@MainActor var fixtureMachine = "iPhone15,2"
@MainActor func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 { fixturePID }
@MainActor func devicemachine() -> String { fixtureMachine }

@MainActor final class MediaDeleteGateFixture {
    let surface: EagleCustomMediaSurface
    var activeID: String?
    var testVersion = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
    var activeKey: String {
        surface == .island ? "eagle.customMedia.activeIslandID" : "eagle.customMedia.activeDockID"
    }
    init(surface: EagleCustomMediaSurface) { self.surface = surface }
''' + methods + '''
}

@main enum Checks {
    @MainActor static func main() {
        let defaults = fixtureDefaults
        defer { defaults.removePersistentDomain(forName: fixtureSuiteName) }
        for (surface, flag) in [(EagleCustomMediaSurface.island, 1), (.dock, 1 << 5)] {
            let fixture = MediaDeleteGateFixture(surface: surface)
            let asset = EagleCustomMediaAsset(id: UUID(), surface: surface, format: .jpeg,
                pixelWidth: 100, pixelHeight: 100, byteCount: 100, duration: nil,
                createdAt: Date(), edit: .init())
            fixture.activeID = asset.id.uuidString
            defaults.set(asset.id.uuidString, forKey: fixture.activeKey)
            defaults.set(flag, forKey: "eagle.auraStudio.activeFlags")
            defaults.set(321, forKey: "eagle.auraStudio.activeSpringBoardPID")

            fixturePID = 0
            precondition(!fixture.isVerifiedActive(asset), "Unknown PID must not show a verified badge")
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Unknown PID must protect active media")
            fixturePID = 321
            precondition(fixture.isVerifiedActive(asset))
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Matching PID must protect active media")
            fixture.testVersion = OperatingSystemVersion(majorVersion: 16, minorVersion: 6, patchVersion: 0)
            fixtureMachine = surface == .island ? "iPhone15,2" : "iPhone14,5"
            precondition(fixture.isVerifiedActive(asset), "Admitted iOS 16 surface and model can show a matching receipt")
            fixtureMachine = "iPad13,1"
            precondition(!fixture.isVerifiedActive(asset), "iPad must not claim an iPhone renderer receipt")
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Unknown hardware admission must preserve imported media")
            if surface == .island {
                fixtureMachine = "iPhone14,5"
                precondition(!fixture.isVerifiedActive(asset), "iOS 16 Island badge requires 14 Pro hardware")
                precondition(fixture.mustRestoreBeforeDeleting(asset), "Rejected Island hardware still protects media")
            }
            fixtureMachine = "iPhone15,2"
            fixture.testVersion = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
            defaults.set(0, forKey: "eagle.auraStudio.activeFlags")
            precondition(!fixture.isVerifiedActive(asset), "Unverified state has no active badge")
            precondition(fixture.mustRestoreBeforeDeleting(asset),
                         "Unverified badge must not permit deleting a possible live effect")
            fixturePID = 0
            precondition(fixture.mustRestoreBeforeDeleting(asset),
                         "Unknown PID must protect a retained media identity even without a badge")
            fixturePID = 322
            precondition(!fixture.isVerifiedActive(asset))
            precondition(!fixture.mustRestoreBeforeDeleting(asset), "Confirmed new PID may release old media")

            fixturePID = 0
            defaults.set(flag, forKey: "eagle.auraStudio.activeFlags")
            defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Missing stored PID must fail closed")
            defaults.set(321, forKey: "eagle.auraStudio.activeSpringBoardPID")
            defaults.set(0, forKey: "eagle.auraStudio.activeFlags")
            defaults.removeObject(forKey: fixture.activeKey)
            precondition(!fixture.mustRestoreBeforeDeleting(asset), "Restore must release media")
            defaults.set(flag, forKey: "eagle.auraStudio.activeFlags")
            fixturePID = 321
            precondition(!fixture.isVerifiedActive(asset),
                         "A stale local ID must not claim media that another surface action replaced")

            defaults.set(flag, forKey: "eagle.auraStudio.activeFlags")
            defaults.set(UUID().uuidString, forKey: fixture.activeKey)
            precondition(!fixture.mustRestoreBeforeDeleting(asset), "Another asset must not be blocked")
            defaults.set(asset.id.uuidString, forKey: fixture.activeKey)
            fixture.testVersion = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Unsupported iOS cannot prove active media is stale from an unknown PID")
            fixturePID = 322
            precondition(!fixture.mustRestoreBeforeDeleting(asset), "A confirmed new PID releases old media on another iOS release")

            // A dedicated receipt protects media after an unrelated flow
            // clears or changes the shared verified badge and PID.
            EagleCustomMediaActiveIdentity.markVerified(id: asset.id, surface: surface,
                                                        springBoardPID: 321, defaults: defaults)
            defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
            fixturePID = 321
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Same dedicated PID protects media after timeout")
            fixturePID = 0
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Unknown live PID must fail closed")
            fixturePID = 322
            precondition(!fixture.mustRestoreBeforeDeleting(asset), "Positive new PID releases old media")
            let dedicatedKey = surface == .island
                ? "eagle.customMedia.activeIslandSpringBoardPID"
                : "eagle.customMedia.activeDockSpringBoardPID"
            defaults.set(0, forKey: dedicatedKey)
            precondition(fixture.mustRestoreBeforeDeleting(asset), "Malformed dedicated receipt must fail closed")
            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: UInt32(flag), defaults: defaults)
            precondition(!fixture.mustRestoreBeforeDeleting(asset), "Verified Restore releases receipt")
        }
        print("PASS: Island/Dock Delete keeps dedicated and legacy media until verified replacement or positive new PID")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-media-delete-gate-") as scratch:
    source = Path(scratch) / "Gate.swift"
    binary = Path(scratch) / "check"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("classes/EagleStoredThemeValues.swift")),
        str(root / app_source_path("EagleCore/Features/EagleSpringBoardEffectIdentity.swift")),
        str(root / app_source_path("EagleCore/Media/EagleCustomMediaModels.swift")),
        str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
