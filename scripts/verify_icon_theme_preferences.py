#!/usr/bin/env python3
"""Verify icon presentation preferences using temporary UserDefaults suites."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation

@main enum Checks {
    @MainActor static func main() {
        let suiteName = "eagle.icon-theme-preferences.fixture." + UUID().uuidString
        let isolatedName = suiteName + ".isolated"
        let defaults = UserDefaults(suiteName: suiteName)!
        let isolatedDefaults = UserDefaults(suiteName: isolatedName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            isolatedDefaults.removePersistentDomain(forName: isolatedName)
        }

        let selectionKey = "lara.iconThemes.selectedThemes"
        let overridesKey = "lara.iconThemes.iconOverrides"
        let shapeKey = "eagle.iconThemes.shape"
        let unrelatedKey = "eagle.fixture.unrelated"
        let preferences = EagleIconThemePreferences(defaults: defaults)
        let isolatedPreferences = EagleIconThemePreferences(defaults: isolatedDefaults)
        precondition(preferences.selectedThemeNames.isEmpty)
        precondition(preferences.iconOverrides.isEmpty)
        precondition(preferences.shapeRawValue.isEmpty)

        let savedSelection = ["東京", "Árbol", "東京"]
        let savedOverrides = ["test.app": "Árbol", "test.other": "東京"]
        defaults.set(savedSelection, forKey: selectionKey)
        defaults.set(savedOverrides, forKey: overridesKey)
        defaults.set("future-rounded", forKey: shapeKey)
        defaults.set("keep", forKey: unrelatedKey)
        precondition(preferences.selectedThemeNames == savedSelection)
        precondition(preferences.iconOverrides == savedOverrides)
        precondition(preferences.shapeRawValue == "future-rounded")
        precondition(defaults.string(forKey: shapeKey) == "future-rounded")

        defaults.set("wrong selection type", forKey: selectionKey)
        let mixedOverrides: [String: Any] = ["test.app": "Árbol", "test.invalid": 1]
        defaults.set(mixedOverrides, forKey: overridesKey)
        defaults.set(["circle"], forKey: shapeKey)
        precondition(preferences.selectedThemeNames.isEmpty)
        precondition(preferences.iconOverrides.isEmpty)
        precondition(preferences.shapeRawValue.isEmpty)
        precondition(defaults.string(forKey: selectionKey) == "wrong selection type")
        precondition(defaults.dictionary(forKey: overridesKey)?["test.invalid"] as? Int == 1)
        precondition(defaults.stringArray(forKey: shapeKey) == ["circle"])

        let newSelection = ["Árbol", "東京", "Árbol"]
        let newOverrides = ["test.other": "Árbol"]
        preferences.selectedThemeNames = newSelection
        preferences.iconOverrides = newOverrides
        preferences.shapeRawValue = "material"
        let restored = EagleIconThemePreferences(defaults: UserDefaults(suiteName: suiteName)!)
        precondition(restored.selectedThemeNames == newSelection)
        precondition(restored.iconOverrides == newOverrides)
        precondition(restored.shapeRawValue == "material")
        precondition(defaults.stringArray(forKey: selectionKey) == newSelection)
        precondition(defaults.dictionary(forKey: overridesKey) as? [String: String] == newOverrides)
        precondition(defaults.string(forKey: shapeKey) == "material")
        precondition(defaults.string(forKey: unrelatedKey) == "keep")
        precondition(isolatedPreferences.selectedThemeNames.isEmpty)
        precondition(isolatedPreferences.iconOverrides.isEmpty)
        precondition(isolatedPreferences.shapeRawValue.isEmpty)
        print("PASS: historical keys, live reads and persisted preferences, malformed values, suite isolation")
    }
}
'''


def main():
    root = Path(__file__).resolve().parents[1]
    source = root / app_source_path("EagleAdapters/IconThemes/EagleIconThemePreferences.swift")
    with tempfile.TemporaryDirectory(prefix="eagle-icon-theme-preferences-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.swift"
        fixture.write_text(FIXTURE)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(fixture), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=15)


if __name__ == "__main__":
    main()
