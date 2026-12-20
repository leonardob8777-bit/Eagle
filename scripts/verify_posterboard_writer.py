#!/usr/bin/env python3
"""Exercise the relocated writer's fingerprint validation on temporary files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_posterboard_safety import verify_source_changes

repo = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/wallpapers/AnimatedWallpapersView.swift")
previous = subprocess.check_output(["git", "show", "e6e1442:lara/views/wallpapers/AnimatedWallpapersView.swift"], cwd=repo, text=True)
start = previous.index("nonisolated enum PosterBoardWriter")
writer = (repo / app_source_path("EagleServices/Wallpapers/EaglePosterBoardWriter.swift")).read_text()
expected = previous[start:].replace(
    "    private static func descriptorFingerprint(at descriptor: URL) throws -> DescriptorFingerprint {",
    "    private static func descriptorFingerprint(at descriptor: URL) throws -> DescriptorFingerprint {\n"
    "        let descriptor = descriptor.resolvingSymlinksInPath().standardizedFileURL", 1,
)
expected = expected.replace(
    "            guard values.isRegularFile == true else { continue }",
    "            guard values.isRegularFile == true else { continue }\n"
    "            let file = file.resolvingSymlinksInPath().standardizedFileURL", 1,
)
assert verify_source_changes(repo) == "import CryptoKit\nimport Foundation\nimport ObjectiveC\n\n" + expected
assert "enum PosterBoardWriter" not in (repo / view_path).read_text()

fixture = r"""
nonisolated enum EaglePosterBoardUUID {
    static func discoverAndSave() -> String? { nil }
    static func supportsSavedUUID() -> Bool { false }
    static var saved: String? { nil }
}
nonisolated enum EagleTendiesProvider {
    static let collections = "collections"
    static let mercury = "mercury"
    static let photos = "photos"
}
nonisolated struct PosterBoardInstallResult {
    let destination: URL
    let wasCreated: Bool
}
@MainActor final class FixtureLog {
    func log(_ message: String) {}
}
@MainActor let globallogger = FixtureLog()
@objc(IPSettingsUtilities) final class FixtureSettingsUtilities: NSObject {}

extension PosterBoardWriter {
    static func fixtureMatches(_ first: URL, _ second: URL) throws -> Bool {
        try descriptorFingerprint(at: first) == descriptorFingerprint(at: second)
    }
    static func fixtureRejectExisting(_ destination: URL) throws {
        try rejectExistingDestination(destination)
    }
}

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let defaults = UserDefaults.standard
        let priorLanguages = defaults.object(forKey: "AppleLanguages")
        defaults.set(["en"], forKey: "AppleLanguages")
        defer {
            if let priorLanguages { defaults.set(priorLanguages, forKey: "AppleLanguages") }
            else { defaults.removeObject(forKey: "AppleLanguages") }
        }
        guard let settingsClass = NSClassFromString("IPSettingsUtilities") as? NSObject.Type else {
            fatalError("The missing-selector fixture class is not registered")
        }
        precondition(!settingsClass.responds(to: NSSelectorFromString("setLanguage:")))
        precondition(defaults.stringArray(forKey: "AppleLanguages") == ["en"])
        precondition(!PosterBoardWriter.refreshCollections(),
                     "An unavailable private language selector must not be invoked")
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let freeDestination = root.appendingPathComponent("free-uuid")
        try PosterBoardWriter.fixtureRejectExisting(freeDestination)
        try fm.createDirectory(at: freeDestination, withIntermediateDirectories: false)
        do {
            try PosterBoardWriter.fixtureRejectExisting(freeDestination)
            fatalError("Replaced a pre-existing descriptor")
        } catch AnimatedWallpaperError.descriptorAlreadyExists {}
        precondition(fm.fileExists(atPath: freeDestination.path))
        let dangling = root.appendingPathComponent("dangling-uuid")
        try fm.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("absent"))
        do {
            try PosterBoardWriter.fixtureRejectExisting(dangling)
            fatalError("Accepted a dangling destination symlink")
        } catch AnimatedWallpaperError.descriptorAlreadyExists {}
        let danglingTarget = try fm.destinationOfSymbolicLink(atPath: dangling.path)
        precondition(danglingTarget == root.appendingPathComponent("absent").path)
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        try fm.createDirectory(at: first.appendingPathComponent("versions/1"), withIntermediateDirectories: true)
        for name in ["com.apple.posterkit.provider.descriptor.identifier", "com.apple.posterkit.role.identifier", "providerInfo.plist"] {
            try Data(repeating: 42, count: 32).write(to: first.appendingPathComponent(name))
        }
        let relativePayload = "versions/1/payload"
        try Data([1, 2, 3]).write(to: first.appendingPathComponent(relativePayload))
        try fm.copyItem(at: first, to: second)
        let originalMatches = try fixtureEqual(first, second)
        precondition(originalMatches)
        let canonicalMatches = try fixtureEqual(first, first.resolvingSymlinksInPath())
        precondition(canonicalMatches)
        try Data([4, 5]).write(to: second.appendingPathComponent(".ignored"))
        let hiddenMatches = try fixtureEqual(first, second)
        precondition(hiddenMatches)
        try Data([1, 2, 4]).write(to: second.appendingPathComponent(relativePayload))
        let corruptMatches = try fixtureEqual(first, second)
        precondition(!corruptMatches)
        try fm.removeItem(at: second.appendingPathComponent("providerInfo.plist"))
        do {
            _ = try PosterBoardWriter.fixtureMatches(first, second)
            fatalError("Accepted a missing providerInfo")
        } catch AnimatedWallpaperError.invalidDescriptor {}
        do {
            _ = try PosterBoardWriter.install(descriptor: first)
            fatalError("Accepted a missing container")
        } catch AnimatedWallpaperError.posterBoardNotFound {}
        print("PASS: absent destination proceeds, existing directory/symlink preserved, fingerprint and container checks")
    }
    static func fixtureEqual(_ first: URL, _ second: URL) throws -> Bool {
        try PosterBoardWriter.fixtureMatches(first, second)
    }
}
"""
# Private fingerprint helpers remain private in production. This extension is
# compiled in the same fixture source solely to read the real helper results.
with tempfile.TemporaryDirectory(prefix="eagle-poster-writer-") as directory:
    folder = Path(directory)
    source = folder / "WriterChecks.swift"
    source.write_text(writer + "\n" + fixture)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor",
        str(repo / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
        str(repo / app_source_path("EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
