#!/usr/bin/env python3
"""Exercise what Eagle System says is on the Island and the Dock, with the values the tools really save."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [ROOT / app_source_path(path) for path in (
    "classes/EagleSurfaceTheme.swift",
    "classes/EagleStoredThemeValues.swift",
    "EagleCore/AuraStudio/EagleAuraStudioMode.swift",
    "EagleCore/DockGallery/EagleDockGalleryStoredSelection.swift",
)]
theme = SOURCES[0].read_text()
hub = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()
assert not any(write in theme for write in (".set(", "removeObject", "register(")), "Eagle System must only read"
assert "EagleSpringBoardEffectIdentity.isCurrent(" in hub, "Eagle System must use the galleries' own check"
# The places that write what is read here.
island = (ROOT / app_source_path("EagleAdapters/Access/EagleIslandGalleryExecutor.swift")).read_text()
dock = (ROOT / app_source_path("EagleAdapters/Access/EagleDockGalleryExecutor.swift")).read_text()
assert 'customID.map { "custom-\\($0.uuidString)" } ?? liveTheme?.id ?? "singularity-live"' in island
assert dock.count('defaults.set(35, forKey: "eagle.auraStudio.activeDockMode")') == 2

FIXTURE = r'''
import Foundation

enum EagleDockGalleryBuiltInTheme: Int { case bubblegum = 15 }

@main struct Checks {
    static func main() {
        let suite = "test.eagle.surface-theme." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = UUID()
        func save(_ values: [String: Any]) {
            defaults.removePersistentDomain(forName: suite)
            values.forEach { defaults.set($1, forKey: "eagle." + $0) }
        }
        func island(_ current: Int = 321) -> EagleSurfaceTheme? { .onIsland(defaults: defaults) { $0 == current } }
        func dock(_ current: Int = 321) -> EagleSurfaceTheme? { .onDock(defaults: defaults) { $0 == current } }

        save([:])
        precondition(island() == nil && dock() == nil)
        // Each key that decides something is noticed when it changes.
        for key in ["auraStudio.activeFlags", "auraStudio.activeSpringBoardPID", "auraStudio.activeIslandMode",
                    "auraStudio.activeIslandRed", "auraStudio.activeDockMode", "auraStudio.activeDockBlue",
                    "homeLabelColor.activePageCount", "homeIconNeon.activeSpringBoardPID"] {
            let before = EagleSurfaceTheme.saved(defaults: defaults)
            defaults.set(7, forKey: "eagle." + key)
            precondition(EagleSurfaceTheme.saved(defaults: defaults) != before, key)
        }
        for key in ["islandGallery.activeLiveID", "dockGallery.activeRemoteID", "customMedia.activeDockID"] {
            let before = EagleSurfaceTheme.saved(defaults: defaults)
            defaults.set("a", forKey: "eagle." + key)
            precondition(EagleSurfaceTheme.saved(defaults: defaults) != before, key)
        }

        // A theme from each collection: neither shows on the other, and a restart takes both off.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 36, "islandGallery.activeLiveID": "terminal-green",
              "auraStudio.activeDockMode": 35, "dockGallery.activeRemoteID": "bart-fortune"])
        precondition(island() == .gallery(id: "terminal-green") && dock() == .gallery(id: "bart-fortune"))
        precondition(island(322) == nil && dock(322) == nil)
        defaults.set(1, forKey: "eagle.auraStudio.activeFlags")
        precondition(island() != nil && dock() == nil)
        defaults.set(32, forKey: "eagle.auraStudio.activeFlags")
        precondition(island() == nil && dock() != nil)
        for damaged in [-1, Int.max] {
            defaults.set(damaged, forKey: "eagle.auraStudio.activeFlags")
            precondition(island() == nil && dock() == nil)
        }

        // The person's own files.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 36, "islandGallery.activeLiveID": "custom-\(file.uuidString)",
              "auraStudio.activeDockMode": 35, "customMedia.activeDockID": file.uuidString])
        precondition(island() == .own(file) && dock() == .own(file))
        defaults.set("custom-damaged", forKey: "eagle.islandGallery.activeLiveID")
        defaults.removeObject(forKey: "eagle.customMedia.activeDockID")
        precondition(island() == .other && dock() == .other)

        // Aura Studio, with each surface's own colour, and Eagle's black and white style.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 1, "auraStudio.activeIslandRed": 10,
              "auraStudio.activeIslandGreen": 20, "auraStudio.activeIslandBlue": 999,
              "auraStudio.activeDockMode": 2, "auraStudio.activeDockRed": -4,
              "auraStudio.activeDockGreen": 5, "auraStudio.activeDockBlue": 6])
        precondition(island() == .aura(.glow, red: 10, green: 20, blue: 255))
        precondition(dock() == .aura(.pulse, red: 0, green: 5, blue: 6))
        defaults.set(37, forKey: "eagle.auraStudio.activeIslandMode")
        precondition(island() == .aura(.eagle, red: 10, green: 20, blue: 255))

        // Styles that come inside Eagle, and Dock themes from before they were online.
        for mode in Array(9...14) + Array(32...34) {
            defaults.set(mode, forKey: "eagle.auraStudio.activeIslandMode")
            precondition(island() == .style(mode: mode))
        }
        for mode in 15...31 {
            defaults.set(mode, forKey: "eagle.auraStudio.activeDockMode")
            precondition(dock() == .gallery(id: EagleDockGalleryStoredSelection.remoteID(forLegacyMode: mode)!))
        }
        for mode in [0, 8, 99, -3] {
            defaults.set(mode, forKey: "eagle.auraStudio.activeIslandMode")
            defaults.set(mode, forKey: "eagle.auraStudio.activeDockMode")
            precondition(island() == .other && dock() == .other)
        }

        save(["homeIconNeon.activeSpringBoardPID": 321, "homeIconNeon.activePageCount": 3])
        precondition(EagleSurfaceTheme.homePages("homeIconNeon", defaults: defaults) { $0 == 321 } == 3)
        precondition(EagleSurfaceTheme.homePages("homeIconNeon", defaults: defaults) { $0 == 322 } == 0)
        precondition(EagleSurfaceTheme.homePages("homeLabelColor", defaults: defaults) { $0 == 321 } == 0)
        print("PASS: Eagle System reads themes, own files, Aura, old styles and Home pages, and nothing after a restart")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-surface-theme-") as scratch:
    fixture = Path(scratch) / "Fixture.swift"
    fixture.write_text(FIXTURE)
    binary = Path(scratch) / "check"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-parse-as-library", *map(str, SOURCES),
                    str(fixture), "-o", str(binary)], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
