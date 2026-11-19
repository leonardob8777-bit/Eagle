#!/usr/bin/env python3
"""Exercise Eagle's imported-font library only inside disposable directories."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
service = root / app_source_path('EagleCore/Fonts/EagleImportedFontLibrary.swift')
picker = (root / app_source_path('views/tweaks/FontPicker.swift')).read_text()
source = service.read_text()
assert all(item not in source for item in ('laramgr', 'EagleAccessManager', 'DarkSword', 'SwiftUI', 'LaraL10n'))
assert all(item not in picker for item in (
    'struct importedfont:', 'private let fontkey =', 'validatedCustomFontRoot(',
    'func load() -> [importedfont]', 'private func save(_ fonts:',
))
assert 'EagleImportedFontLibrary().load()' in picker
assert 'fontLibrary.importFont(url, into: customfonts)' in picker
assert 'fontLibrary.remove(font, from: customfonts)' in picker

swift = r'''
import Foundation

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let domain = "eagle.font.library.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let root = base.appendingPathComponent("Custom", isDirectory: true)
        let library = EagleImportedFontLibrary(defaults: defaults, fileManager: fm, root: root)
        precondition(library.load().isEmpty)

        let source = base.appendingPathComponent("Sample.ttf")
        try Data("font-content".utf8).write(to: source)
        let imported = try library.importFont(source, into: [])
        precondition(imported.count == 1 && imported[0].name == "Sample")
        let stored = root.appendingPathComponent("Sample.ttf")
        precondition(imported[0].path == stored.path)
        let copied = try Data(contentsOf: stored)
        precondition(copied == Data("font-content".utf8))
        precondition(library.load().map(\.path) == imported.map(\.path))

        try Data("changed-source".utf8).write(to: source)
        let duplicate = try library.importFont(source, into: imported)
        precondition(duplicate.map(\.path) == imported.map(\.path))
        let unchanged = try Data(contentsOf: stored)
        precondition(unchanged == Data("font-content".utf8))

        let outside = base.appendingPathComponent("keep.ttf")
        try Data("keep".utf8).write(to: outside)
        do {
            _ = try library.remove(EagleImportedFont(name: "keep", path: outside.path), from: imported)
            fatalError("Outside path was removed")
        } catch EagleImportedFontLibrary.RemovalError.outsideLibrary { }
        precondition(fm.fileExists(atPath: outside.path) && library.load().map(\.path) == imported.map(\.path))

        let alias = root.appendingPathComponent("Alias.ttf")
        try fm.createSymbolicLink(at: alias, withDestinationURL: outside)
        do {
            _ = try library.remove(EagleImportedFont(name: "Alias", path: alias.path), from: imported)
            fatalError("Symlink was removed")
        } catch { }
        precondition(fm.fileExists(atPath: alias.path) && fm.fileExists(atPath: outside.path))

        let removed = try library.remove(imported[0], from: imported)
        precondition(removed.isEmpty && !fm.fileExists(atPath: stored.path) && library.load().isEmpty)
        let missing = try library.remove(imported[0], from: imported)
        precondition(missing.isEmpty)

        let legacy = root.appendingPathComponent("Legacy.ttf")
        try Data("old-record".utf8).write(to: legacy)
        let legacyJSON = "[{\"name\":\"Legacy\",\"path\":\"\(legacy.path)\"}]"
        defaults.set(Data(legacyJSON.utf8), forKey: "customfonts")
        let migrated = library.load()
        precondition(migrated.count == 1 && migrated[0].name == "Legacy" && migrated[0].path == legacy.path)
        _ = try library.remove(migrated[0], from: migrated)

        let stale = EagleImportedFont(name: "Gone", path: root.appendingPathComponent("Gone.ttf").path)
        library.save([stale])
        precondition(library.load().isEmpty)
        precondition(defaults.data(forKey: "customfonts") != nil)

        let linkedRoot = base.appendingPathComponent("LinkedCustom", isDirectory: true)
        try fm.createSymbolicLink(at: linkedRoot, withDestinationURL: root)
        let unsafe = EagleImportedFontLibrary(defaults: defaults, fileManager: fm, root: linkedRoot)
        do {
            _ = try unsafe.importFont(source, into: [])
            fatalError("Symlink root accepted")
        } catch { }
        precondition(!fm.fileExists(atPath: root.appendingPathComponent("Sample.ttf").path))
        print("PASS: import, legacy preference, duplicate, stale cleanup, selective removal and path guards")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-imported-font-check-') as directory:
    folder = Path(directory)
    test = folder / 'Checks.swift'
    test.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(service), str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
