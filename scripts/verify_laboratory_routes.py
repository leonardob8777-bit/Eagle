#!/usr/bin/env python3
"""Exercise production Home search/channel policy without native device access."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
home = (root / "lara/views/new/EagleHomeView.swift").read_text()
policy = (root / "lara/config/EagleFeaturePolicy.swift").read_text()
language = (root / "lara/EagleCore/Localization/EagleLocalization.swift").read_text() + "\n" + (root / "lara/config/LaraLanguage.swift").read_text()

def block(source, marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

# Presentation wiring checks complement the executable search tests below.
assert "if EagleFeaturePolicy.allows(.advancedSystemTools, channel: currentChannel) {\n                        laboratoryTools" in home
assert "showingLaboratory = true" in block(home, "private var laboratoryTools:")
assert '.sheet(isPresented: $showingLaboratory) {\n                LaboratoryToolsView()\n            }' in home
assert "if route == .advancedSettings {\n            Button { showingSettings = true }" in home
assert "SettingsView()" in block(home, "private func toolDestination(")

route = (root / "lara/EagleCore/Home/EagleHomeToolRoute.swift").read_text()
assert """let query = EagleHomeToolRoute.normalizedQuery(toolSearchQuery)
        let results = EagleHomeToolRoute.search(
            query,
            includesAdvancedSettings: EagleFeaturePolicy.allows(.advancedSystemTools, channel: currentChannel)
        )""" in home
assert "toolSearchResults(results)" in home
# Scene types are irrelevant to routing; retain the complete production policy.
stubs = "enum EagleSceneAuraMode { case glow, pulse, rainbow, tint }; enum EagleSceneAuraTarget { case island, dock }\n"
test = r'''
for channel in EagleReleaseChannel.allCases {
    let labExpected = channel == .experimental
    let includesAdvanced = EagleFeaturePolicy.allows(.advancedSystemTools, channel: channel)
    func search(_ term: String) -> [EagleHomeToolRoute] {
        EagleHomeToolRoute.search(
            EagleHomeToolRoute.normalizedQuery(term),
            includesAdvancedSettings: includesAdvanced
        )
    }
    precondition(!search("guardian").contains(.eagleSystem))
    for term in ["Laboratory", " laboratorio ", "LAB", "RemoteCall", "kernelcache"] {
        precondition(search(term).contains(.advancedSettings) == labExpected, term)
    }
    precondition(search("Hide Dock") == [.hideSurfaces])
    precondition(search(" GALERIA ") == [.wallpapers, .islandGallery, .dockGallery])
    precondition(search("wallpapers") == [.wallpapers])
    precondition(search("  ").isEmpty)
    precondition(search("no such tool").isEmpty)
}
precondition(EagleFeaturePolicy.channel(from: "corrupt") == .stable)
print("PASS: Laboratory accessible/searchable only in Laboratory; existing routes preserved; unknown channels fail closed")
'''
with tempfile.TemporaryDirectory(prefix="eagle-laboratory-qa-") as directory:
    directory = Path(directory)
    source = directory / "main.swift"
    source.write_text("import Foundation\n" + language + stubs + policy + route + test)
    executable = directory / "routes"
    subprocess.run(["xcrun", "swiftc", str(source), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
