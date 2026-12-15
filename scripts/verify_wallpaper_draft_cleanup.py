#!/usr/bin/env python3
"""Reproduce the old pathname deletion race and exercise the FD cleanup."""
from pathlib import Path
import subprocess
import tempfile


repo = Path(__file__).resolve().parents[1]
source_path = "EagleSources/EagleServices/Wallpapers/EagleWallpaperBuilder.swift"
old = subprocess.check_output(["git", "show", f"e33a3f5d:{source_path}"], cwd=repo, text=True)
current = (repo / source_path).read_text()
old_helper = old[old.index("/// Removes only completed names"):old.index("nonisolated enum AnimatedWallpaperBuilder")]
new_helper = current[current.index("nonisolated struct EagleWallpaperDraftIdentity"):current.index("nonisolated enum AnimatedWallpaperBuilder")]

baseline = r'''
import Foundation
import Darwin

nonisolated final class SwapManager: FileManager, @unchecked Sendable {
    let target: URL
    let spare: URL
    let victim: URL
    init(target: URL, spare: URL, victim: URL) {
        self.target = target; self.spare = spare; self.victim = victim
        super.init()
    }
    override func removeItem(at url: URL) throws {
        if url.standardizedFileURL == target.standardizedFileURL {
            try super.moveItem(at: url, to: spare)
            try super.moveItem(at: victim, to: url)
        }
        try super.removeItem(at: url)
    }
}

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        try fm.createDirectory(at: drafts, withIntermediateDirectories: false)
        let old = drafts.appendingPathComponent("EaglePoster-" + UUID().uuidString)
        let victim = root.appendingPathComponent("victim")
        let spare = root.appendingPathComponent("spare")
        try fm.createDirectory(at: old, withIntermediateDirectories: false)
        try fm.createDirectory(at: victim, withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: victim.appendingPathComponent("secret.txt"))
        let removed = EagleWallpaperBuildDrafts.pruneOrphans(
            in: drafts, fileManager: SwapManager(target: old, spare: spare, victim: victim)
        )
        precondition(removed == 1 && fm.fileExists(atPath: spare.path))
        precondition(!fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: victim.path))
        print("RED baseline: substituted directory was recursively deleted")
    }
}
'''

fixed = r'''
import Foundation
import Darwin

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        func directory(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        func old(_ parent: URL) -> URL {
            parent.appendingPathComponent("EaglePoster-" + UUID().uuidString)
        }
        func populate(_ draft: URL, frames: Int = 1) throws {
            let descriptor = draft.appendingPathComponent(UUID().uuidString)
            let assets = descriptor.appendingPathComponent(
                "versions/1/contents/9183.Custom-810w-1080h@2x~ipad.wallpaper/" +
                "9183.Custom_Background-810w-1080h@2x~ipad.ca/assets"
            )
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            for index in 0..<frames {
                try Data([UInt8(index % 256)]).write(to: assets.appendingPathComponent("\(index).jpg"))
            }
            try Data("provider".utf8).write(to: descriptor.appendingPathComponent("providerInfo.plist"))
        }
        func secret(_ dir: URL) throws {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try Data("keep".utf8).write(to: dir.appendingPathComponent("secret.txt"))
        }

        // A real old draft is removed; a selected source, a current draft,
        // an unknown name and a root-level symlink remain untouched.
        let normal = try directory("normal")
        let valid = old(normal)
        try fm.createDirectory(at: valid, withIntermediateDirectories: false)
        try populate(valid, frames: 300)
        let selected = old(normal)
        try fm.createDirectory(at: selected, withIntermediateDirectories: false)
        let movie = selected.appendingPathComponent("selected.mov")
        try Data([9]).write(to: movie)
        let current = EagleWallpaperBuildDrafts.newDirectory(in: normal, kind: .still)
        try fm.createDirectory(at: current, withIntermediateDirectories: false)
        let unrelated = normal.appendingPathComponent("EaglePoster-not-a-build")
        try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let outside = try directory("outside")
        let linked = old(normal)
        try fm.createSymbolicLink(at: linked, withDestinationURL: outside)
        precondition(EagleWallpaperBuildDrafts.pruneOrphans(in: normal, preserving: movie) == 1)
        precondition(!fm.fileExists(atPath: valid.path))
        for entry in [selected, current, unrelated, linked, outside] {
            precondition(fm.fileExists(atPath: entry.path))
        }

        // Swap just before quarantine: the original identity no longer owns
        // the name. No recursive deletion may start.
        let before = try directory("before")
        let prior = old(before)
        try fm.createDirectory(at: prior, withIntermediateDirectories: false)
        try populate(prior)
        let victim = root.appendingPathComponent("victim-before")
        try secret(victim)
        let spare = root.appendingPathComponent("spare-before")
        let beforeCount = EagleWallpaperBuildDrafts.pruneOrphans(in: before, beforeQuarantine: { entry in
            precondition(entry.standardizedFileURL == prior.standardizedFileURL)
            try! fm.moveItem(at: prior, to: spare)
            try! fm.moveItem(at: victim, to: prior)
        })
        precondition(beforeCount == 0 && fm.fileExists(atPath: spare.path))
        precondition(fm.fileExists(atPath: prior.appendingPathComponent("secret.txt").path))

        // Swap the randomized quarantine after rename: identity mismatch
        // leaves the substitute intact and never descends into it.
        let after = try directory("after")
        let oldAfter = old(after)
        try fm.createDirectory(at: oldAfter, withIntermediateDirectories: false)
        try populate(oldAfter)
        let afterVictim = root.appendingPathComponent("victim-after")
        try secret(afterVictim)
        let afterSpare = root.appendingPathComponent("spare-after")
        var substitutedQuarantine: URL?
        let afterCount = EagleWallpaperBuildDrafts.pruneOrphans(in: after, afterQuarantine: { privateURL in
            substitutedQuarantine = privateURL
            try! fm.moveItem(at: privateURL, to: afterSpare)
            try! fm.moveItem(at: afterVictim, to: privateURL)
        })
        precondition(afterCount == 0 && fm.fileExists(atPath: afterSpare.path))
        precondition(fm.fileExists(atPath: substitutedQuarantine!.appendingPathComponent("secret.txt").path))
        precondition(!fm.fileExists(atPath: oldAfter.path))

        // Partial and completed builds use the same captured-identity cleanup.
        let partial = EagleWallpaperBuildDrafts.newDirectory(in: root, kind: .poster)
        let partialIdentity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: partial)
        try fm.createDirectory(at: partial.appendingPathComponent(UUID().uuidString),
                               withIntermediateDirectories: false)
        precondition(EagleWallpaperBuildDrafts.removeOwnedDirectory(at: partial, identity: partialIdentity))
        precondition(!EagleWallpaperBuildDrafts.removeOwnedDirectory(at: partial, identity: partialIdentity))

        // A same-name replacement after creation is not a cleanup target.
        let occupied = EagleWallpaperBuildDrafts.newDirectory(in: root, kind: .still)
        let occupiedIdentity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: occupied)
        let moved = root.appendingPathComponent("moved-original")
        try fm.moveItem(at: occupied, to: moved)
        let replacement = root.appendingPathComponent("replacement")
        try secret(replacement)
        try fm.moveItem(at: replacement, to: occupied)
        precondition(!EagleWallpaperBuildDrafts.removeOwnedDirectory(at: occupied, identity: occupiedIdentity))
        precondition(fm.fileExists(atPath: occupied.appendingPathComponent("secret.txt").path))

        // Unexpected children and nested symlinks abort cleanup, never
        // traverse the link or a plausible but foreign tree.
        let malformed = EagleWallpaperBuildDrafts.newDirectory(in: root, kind: .poster)
        let malformedIdentity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: malformed)
        let descriptor = malformed.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: descriptor, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: descriptor.appendingPathComponent("versions"), withDestinationURL: outside)
        precondition(!EagleWallpaperBuildDrafts.removeOwnedDirectory(at: malformed, identity: malformedIdentity))
        precondition(fm.fileExists(atPath: malformed.path) && fm.fileExists(atPath: outside.path))

        // A valid sibling can be cleaned before a later malformed branch.
        // The operation is best effort, but an unexpected file and a linked
        // outside directory are never recursively removed.
        let mixed = EagleWallpaperBuildDrafts.newDirectory(in: root, kind: .still)
        let mixedIdentity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: mixed)
        let mixedWallpaper = mixed.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("versions/1/contents/9183.Eagle-810w-1080h@2x~ipad.wallpaper")
        let mixedBackground = mixedWallpaper.appendingPathComponent("9183.Eagle_Background-810w-1080h@2x~ipad.ca")
        let mixedFloating = mixedWallpaper.appendingPathComponent("9183.Eagle_Floating-810w-1080h@2x~ipad.ca")
        try fm.createDirectory(at: mixedBackground.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data([1]).write(to: mixedBackground.appendingPathComponent("assets/0.jpg"))
        try fm.createDirectory(at: mixedFloating, withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: mixedFloating.appendingPathComponent("unexpected.txt"))
        try fm.createSymbolicLink(at: mixedFloating.appendingPathComponent("assets"), withDestinationURL: outside)
        precondition(!EagleWallpaperBuildDrafts.removeOwnedDirectory(at: mixed, identity: mixedIdentity))
        precondition(fm.fileExists(atPath: mixedFloating.appendingPathComponent("unexpected.txt").path))
        precondition(fm.fileExists(atPath: mixedFloating.appendingPathComponent("assets").path))
        precondition(fm.fileExists(atPath: outside.path))

        // A crowded tmp still prunes early candidates with a bounded scan.
        let crowded = try directory("crowded")
        let early = old(crowded)
        try fm.createDirectory(at: early, withIntermediateDirectories: false)
        for i in 0..<300 {
            try Data([1]).write(to: crowded.appendingPathComponent("unrelated-\(i)"))
        }
        precondition(EagleWallpaperBuildDrafts.pruneOrphans(in: crowded) == 1)
        print("GREEN: normal, source, current draft, symlink, before/after swap, cleanup and crowded tmp")
    }
}
'''


def compile_and_run(source: str, helper: str, output: Path) -> None:
    source_file = output.with_suffix(".swift")
    source_file.write_text("import Foundation\nimport Darwin\n\n" + helper + "\n" + source)
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "-warnings-as-errors",
         str(source_file), "-o", str(output)], check=True, timeout=60
    )
    subprocess.run([str(output)], check=True, timeout=30)


with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-draft-cleanup-") as directory:
    work = Path(directory)
    compile_and_run(baseline, old_helper, work / "baseline")
    compile_and_run(fixed, new_helper, work / "current")
