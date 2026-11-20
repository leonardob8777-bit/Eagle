#!/usr/bin/env python3
"""Check font repository preference compatibility without network or user defaults writes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
source = root / app_source_path('EagleCore/Fonts/EagleFontRepositorySettings.swift')
text = source.read_text()
assert all(name not in text for name in ('laramgr', 'EagleAccessManager', 'DarkSword', 'URLSession', 'SwiftUI'))

swift = r'''
import Foundation

@main struct Checks {
    static func main() throws {
        let domain = "eagle.font.repository.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = EagleFontRepositorySettings.current
        let legacyURL = "https://raw.githubusercontent.com/rooootdev/larafonts/main/fonts.json"
        let defaultURL = "eagle-fonts://bundled"
        precondition(settings.preferencesKey == "fontrepos")
        precondition(settings.defaultURL == defaultURL)
        precondition(settings.load(from: defaults) == [defaultURL])
        precondition(settings.isDefault(defaultURL) && !settings.isDefault(legacyURL))
        precondition(!settings.isDefault("https://example.com/fonts.json"))

        let urls = ["https://example.com/one.json", legacyURL]
        settings.save(urls, to: defaults)
        precondition(settings.load(from: defaults) == urls)
        let stored = defaults.data(forKey: "fontrepos")!
        let decoded = try JSONDecoder().decode([String].self, from: stored)
        precondition(decoded == urls)

        defaults.set(Data("[]".utf8), forKey: "fontrepos")
        precondition(settings.load(from: defaults) == [defaultURL])
        defaults.set(Data("not json".utf8), forKey: "fontrepos")
        precondition(settings.load(from: defaults) == [defaultURL])

        let alternate = EagleFontRepositorySettings(
            preferencesKey: "eagle.test.catalogs",
            defaultURL: "https://example.com/eagle.json"
        )
        precondition(alternate.load(from: defaults) == [alternate.defaultURL])
        alternate.save(["https://example.com/other.json"], to: defaults)
        precondition(alternate.load(from: defaults) == ["https://example.com/other.json"])
        precondition(settings.load(from: defaults) == [defaultURL])
        print("PASS: Eagle default, legacy key/saved repositories, ordered JSON, invalid/empty fallback and injected catalog settings")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-font-repository-settings-') as directory:
    folder = Path(directory)
    test = folder / 'Checks.swift'
    test.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(source), str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
