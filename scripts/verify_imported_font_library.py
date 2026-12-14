#!/usr/bin/env python3
"""Exercise Eagle's imported-font library only inside disposable directories."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
service = root / app_source_path('EagleCore/Fonts/EagleImportedFontLibrary.swift')
bounded = root / app_source_path('EagleCore/Networking/EagleBoundedDownloadedData.swift')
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
assert 'EagleBoundedDownloadedData.copyLocalFile(' in source
assert 'fileManager.copyItem(at: url, to: destination)' not in source
assert 'startAccessingSecurityScopedResource()' in picker
assert 'EagleFontRepositoryTransport.readBoundedData(' in picker
assert 'Data(contentsOf: fileurl)' not in picker

swift = r'''
import Darwin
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
        func expectBytes(_ expected: String, at url: URL) throws {
            let actual = try Data(contentsOf: url)
            precondition(actual == Data(expected.utf8), "Unexpected bytes at \(url.lastPathComponent)")
        }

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

        // A selected file can change after import; the private copy remains stable.
        try expectBytes("changed-source", at: source)
        try expectBytes("font-content", at: stored)

        let oversized = base.appendingPathComponent("Oversized.ttf")
        try Data().write(to: oversized)
        let oversizedHandle = try FileHandle(forWritingTo: oversized)
        try oversizedHandle.truncate(atOffset: UInt64(EagleImportedFontLibrary.maximumFontBytes + 1))
        try oversizedHandle.close()
        do {
            _ = try library.importFont(oversized, into: imported)
            fatalError("Oversized source was imported")
        } catch let error as URLError {
            precondition(error.code == .dataLengthExceedsMaximum)
        }
        precondition(!fm.fileExists(atPath: root.appendingPathComponent("Oversized.ttf").path))
        precondition(library.load().map(\.path) == imported.map(\.path))

        let linkedSource = base.appendingPathComponent("LinkedSource.ttf")
        try fm.createSymbolicLink(at: linkedSource, withDestinationURL: source)
        do {
            _ = try library.importFont(linkedSource, into: imported)
            fatalError("Symlink source was imported")
        } catch { }
        precondition(!fm.fileExists(atPath: root.appendingPathComponent("LinkedSource.ttf").path))

        // A source replaced by a link before copying must never be followed.
        let replacedSource = base.appendingPathComponent("ReplacedSource.ttf")
        try Data("original".utf8).write(to: replacedSource)
        try fm.removeItem(at: replacedSource)
        try fm.createSymbolicLink(at: replacedSource, withDestinationURL: source)
        do {
            _ = try library.importFont(replacedSource, into: imported)
            fatalError("Replaced source was followed")
        } catch { }
        precondition(!fm.fileExists(atPath: root.appendingPathComponent("ReplacedSource.ttf").path))

        // Existing ordinary copies are retained for legacy installations.
        let collisionSource = base.appendingPathComponent("Collision.ttf")
        let collision = root.appendingPathComponent("Collision.ttf")
        try Data("new selection".utf8).write(to: collisionSource)
        try Data("old private copy".utf8).write(to: collision)
        let reused = try library.importFont(collisionSource, into: imported)
        precondition(reused.count == 2 && reused[1].path == collision.path)
        try expectBytes("old private copy", at: collision)
        try expectBytes("new selection", at: collisionSource)

        let outside = base.appendingPathComponent("keep.ttf")
        try Data("keep".utf8).write(to: outside)
        let linkedDestinationSource = base.appendingPathComponent("LinkedDestination.ttf")
        let linkedDestination = root.appendingPathComponent("LinkedDestination.ttf")
        try Data("new".utf8).write(to: linkedDestinationSource)
        try fm.createSymbolicLink(at: linkedDestination, withDestinationURL: outside)
        do {
            _ = try library.importFont(linkedDestinationSource, into: reused)
            fatalError("Symlink destination was reused")
        } catch { }
        try expectBytes("keep", at: outside)
        precondition(library.load().map(\.path) == reused.map(\.path))

        let hardDestinationSource = base.appendingPathComponent("HardDestination.ttf")
        let hardDestination = root.appendingPathComponent("HardDestination.ttf")
        try Data("new".utf8).write(to: hardDestinationSource)
        precondition(Darwin.link(outside.path, hardDestination.path) == 0)
        do {
            _ = try library.importFont(hardDestinationSource, into: reused)
            fatalError("Hardlinked destination was reused")
        } catch { }
        try expectBytes("keep", at: outside)

        let blockedSource = base.appendingPathComponent("Blocked.ttf")
        let blocked = root.appendingPathComponent("Blocked.ttf", isDirectory: true)
        try Data("new".utf8).write(to: blockedSource)
        try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
        let sentinel = blocked.appendingPathComponent("keep")
        try Data("old".utf8).write(to: sentinel)
        do {
            _ = try library.importFont(blockedSource, into: reused)
            fatalError("Occupied directory was reused")
        } catch { }
        try expectBytes("old", at: sentinel)

        let oversizedDestinationSource = base.appendingPathComponent("LargeCollision.ttf")
        let oversizedDestination = root.appendingPathComponent("LargeCollision.ttf")
        try Data("new".utf8).write(to: oversizedDestinationSource)
        try Data().write(to: oversizedDestination)
        let destinationHandle = try FileHandle(forWritingTo: oversizedDestination)
        try destinationHandle.truncate(atOffset: UInt64(EagleImportedFontLibrary.maximumFontBytes + 1))
        try destinationHandle.close()
        do {
            _ = try library.importFont(oversizedDestinationSource, into: reused)
            fatalError("Oversized destination was reused")
        } catch let error as URLError {
            precondition(error.code == .dataLengthExceedsMaximum)
        }
        let collisionSize = try fm.attributesOfItem(atPath: oversizedDestination.path)[.size] as? NSNumber
        precondition(collisionSize?.intValue == EagleImportedFontLibrary.maximumFontBytes + 1)

        // Cleanup must not delete a new file placed at a failed copy's path.
        let cleanupPath = base.appendingPathComponent("cleanup.ttf")
        let movedOwned = base.appendingPathComponent("moved-owned.ttf")
        try Data("partial copy".utf8).write(to: cleanupPath)
        var ownedInfo = stat()
        precondition(Darwin.lstat(cleanupPath.path, &ownedInfo) == 0)
        try fm.moveItem(at: cleanupPath, to: movedOwned)
        try Data("other writer".utf8).write(to: cleanupPath)
        EagleBoundedDownloadedData.removeOwnedFile(cleanupPath, matching: ownedInfo)
        try expectBytes("other writer", at: cleanupPath)
        try expectBytes("partial copy", at: movedOwned)
        var replacementInfo = stat()
        precondition(Darwin.lstat(cleanupPath.path, &replacementInfo) == 0)
        EagleBoundedDownloadedData.removeOwnedFile(cleanupPath, matching: replacementInfo)
        precondition(!fm.fileExists(atPath: cleanupPath.path))

        do {
            _ = try library.remove(EagleImportedFont(name: "keep", path: outside.path), from: reused)
            fatalError("Outside path was removed")
        } catch EagleImportedFontLibrary.RemovalError.outsideLibrary { }
        precondition(fm.fileExists(atPath: outside.path) && library.load().map(\.path) == reused.map(\.path))

        let alias = root.appendingPathComponent("Alias.ttf")
        try fm.createSymbolicLink(at: alias, withDestinationURL: outside)
        do {
            _ = try library.remove(EagleImportedFont(name: "Alias", path: alias.path), from: reused)
            fatalError("Symlink was removed")
        } catch { }
        precondition(fm.fileExists(atPath: alias.path) && fm.fileExists(atPath: outside.path))

        let removed = try library.remove(imported[0], from: reused)
        precondition(removed.count == 1 && !fm.fileExists(atPath: stored.path))
        let missing = try library.remove(imported[0], from: removed)
        precondition(missing.count == 1)
        let empty = try library.remove(removed[0], from: removed)
        precondition(empty.isEmpty && library.load().isEmpty)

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
        print("PASS: bounded import, source changes, symlinks, safe collision, hardlink, legacy preferences and selective removal")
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
        str(bounded), str(service), str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
