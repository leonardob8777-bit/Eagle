import Foundation

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let drafts = root.appendingPathComponent("cache", isDirectory: true)
        let legacy = root.appendingPathComponent("documents", isDirectory: true)
        try fm.createDirectory(at: drafts, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("selected.mov")
        try Data([1, 2, 3]).write(to: source)
        let oldCache = drafts.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        let oldDocuments = legacy.appendingPathComponent("\(UUID().uuidString).mov")
        let userCache = drafts.appendingPathComponent("my-video.mov")
        let userDocuments = legacy.appendingPathComponent("my-video.mov")
        for file in [oldCache, oldDocuments, userCache, userDocuments] {
            try Data([9]).write(to: file)
        }

        var first: EagleWallpaperMovie? = try EagleWallpaperMovie.importedCopy(
            from: source, draftsDirectory: drafts, legacyDirectory: legacy
        )
        let firstURL = first!.url
        precondition(fm.fileExists(atPath: firstURL.path))
        let firstBytes = try Data(contentsOf: firstURL)
        precondition(firstBytes == Data([1, 2, 3]))
        precondition(!fm.fileExists(atPath: oldCache.path) && !fm.fileExists(atPath: oldDocuments.path))
        precondition(fm.fileExists(atPath: userCache.path) && fm.fileExists(atPath: userDocuments.path))
        precondition(fm.fileExists(atPath: source.path))

        var second: EagleWallpaperMovie? = try EagleWallpaperMovie.importedCopy(
            from: source, draftsDirectory: drafts, legacyDirectory: legacy
        )
        let secondURL = second!.url
        precondition(firstURL != secondURL && fm.fileExists(atPath: firstURL.path))
        first = nil
        precondition(!fm.fileExists(atPath: firstURL.path) && fm.fileExists(atPath: secondURL.path))
        var installerOwner = second
        second = nil
        precondition(installerOwner?.url == secondURL && fm.fileExists(atPath: secondURL.path))
        installerOwner = nil
        precondition(!fm.fileExists(atPath: secondURL.path))

        var replacedLease: EagleWallpaperMovie? = try EagleWallpaperMovie.importedCopy(
            from: source, draftsDirectory: drafts, legacyDirectory: legacy
        )
        let replacedPath = replacedLease!.url
        let movedOwned = drafts.appendingPathComponent("moved-owned.mov")
        try fm.moveItem(at: replacedPath, to: movedOwned)
        try Data([0xEE]).write(to: replacedPath)
        replacedLease = nil
        let replacementBytes = try Data(contentsOf: replacedPath)
        precondition(replacementBytes == Data([0xEE]),
                     "A draft lease removed a replacement file")
        precondition(fm.fileExists(atPath: movedOwned.path))
        try fm.removeItem(at: replacedPath)
        try fm.removeItem(at: movedOwned)

        let empty = root.appendingPathComponent("empty.mov")
        try Data().write(to: empty)
        do {
            _ = try EagleWallpaperMovie.importedCopy(from: empty, draftsDirectory: drafts, legacyDirectory: legacy)
            preconditionFailure("Accepted an empty video")
        } catch EagleWallpaperMovieError.invalidFile {}

        let oversized = root.appendingPathComponent("oversized.mov")
        fm.createFile(atPath: oversized.path, contents: nil)
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: UInt64(EagleWallpaperMovie.maximumBytes + 1))
        try handle.close()
        do {
            _ = try EagleWallpaperMovie.importedCopy(from: oversized, draftsDirectory: drafts, legacyDirectory: legacy)
            preconditionFailure("Accepted an oversized video")
        } catch EagleWallpaperMovieError.tooLarge {}
        let remaining = try fm.contentsOfDirectory(at: drafts, includingPropertiesForKeys: nil)
        precondition(remaining.map(\.lastPathComponent) == [userCache.lastPathComponent])

        let linkedSource = root.appendingPathComponent("linked-selected.mov")
        try fm.createSymbolicLink(at: linkedSource, withDestinationURL: source)
        let rejectedLinkCopy = drafts.appendingPathComponent("rejected-link.mov")
        do {
            _ = try EagleWallpaperMovie.copyPickedMovie(
                from: linkedSource, to: rejectedLinkCopy, expectedSize: 3
            )
            preconditionFailure("Followed a symbolic-link movie source")
        } catch EagleWallpaperMovieError.invalidFile {
            precondition(!fm.fileExists(atPath: rejectedLinkCopy.path))
        }
        let occupied = drafts.appendingPathComponent("occupied.mov")
        try Data([0xEE]).write(to: occupied)
        do {
            _ = try EagleWallpaperMovie.copyPickedMovie(from: source, to: occupied, expectedSize: 3)
            preconditionFailure("Replaced an occupied movie draft")
        } catch {
            let occupant = try Data(contentsOf: occupied)
            precondition(occupant == Data([0xEE]))
        }
        let victim = root.appendingPathComponent("victim.txt")
        try Data([0xAB]).write(to: victim)
        let linkedDestination = drafts.appendingPathComponent("linked-destination.mov")
        try fm.createSymbolicLink(at: linkedDestination, withDestinationURL: victim)
        do {
            _ = try EagleWallpaperMovie.copyPickedMovie(
                from: source, to: linkedDestination, expectedSize: 3
            )
            preconditionFailure("Followed a symbolic-link movie destination")
        } catch {
            let victimBytes = try Data(contentsOf: victim)
            precondition(victimBytes == Data([0xAB]))
            precondition(fm.fileExists(atPath: linkedDestination.path))
        }
        let mismatched = drafts.appendingPathComponent("mismatched.mov")
        do {
            _ = try EagleWallpaperMovie.copyPickedMovie(from: source, to: mismatched, expectedSize: 2)
            preconditionFailure("Accepted a movie changed after the first size check")
        } catch EagleWallpaperMovieError.invalidFile {
            precondition(!fm.fileExists(atPath: mismatched.path),
                         "A rejected owned movie draft was retained")
        }

        let cacheSource = drafts.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        try Data([6, 7]).write(to: cacheSource)
        do {
            let imported = try EagleWallpaperMovie.importedCopy(
                from: cacheSource, draftsDirectory: drafts, legacyDirectory: legacy
            )
            let copied = try Data(contentsOf: imported.url)
            precondition(copied == Data([6, 7]) && fm.fileExists(atPath: cacheSource.path))
        }
        let legacySource = legacy.appendingPathComponent("\(UUID().uuidString).mov")
        try Data([8, 9]).write(to: legacySource)
        do {
            let imported = try EagleWallpaperMovie.importedCopy(
                from: legacySource, draftsDirectory: drafts, legacyDirectory: legacy
            )
            let copied = try Data(contentsOf: imported.url)
            precondition(copied == Data([8, 9]) && fm.fileExists(atPath: legacySource.path))
        }

        // With only owned files present, the scan and deletion budgets are
        // independently observable. A later import can remove another batch.
        let budgetCache = root.appendingPathComponent("budget-cache", isDirectory: true)
        let budgetLegacy = root.appendingPathComponent("budget-legacy", isDirectory: true)
        try fm.createDirectory(at: budgetCache, withIntermediateDirectories: true)
        try fm.createDirectory(at: budgetLegacy, withIntermediateDirectories: true)
        for _ in 0..<24 {
            try Data([1]).write(to: budgetCache.appendingPathComponent(
                "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
            ))
            try Data([1]).write(to: budgetLegacy.appendingPathComponent("\(UUID().uuidString).mov"))
        }
        let shortCache = EagleWallpaperMovie.prunePreviousSessionDrafts(
            in: budgetCache, preserving: source,
            maximumScannedEntries: 3, maximumRemovals: 100
        )
        let shortLegacy = EagleWallpaperMovie.pruneLegacyDrafts(
            in: budgetLegacy, preserving: source,
            maximumScannedEntries: 3, maximumRemovals: 100
        )
        precondition(shortCache.scanned == 3 && shortCache.removed == 3)
        precondition(shortLegacy.scanned == 3 && shortLegacy.removed == 3)
        let nextCache = EagleWallpaperMovie.prunePreviousSessionDrafts(
            in: budgetCache, preserving: source
        )
        let nextLegacy = EagleWallpaperMovie.pruneLegacyDrafts(
            in: budgetLegacy, preserving: source
        )
        precondition(nextCache.removed == 8 && nextCache.scanned <= 256)
        precondition(nextLegacy.removed == 8 && nextLegacy.scanned <= 256)
        let remainingCache = try fm.contentsOfDirectory(atPath: budgetCache.path)
        let remainingLegacy = try fm.contentsOfDirectory(atPath: budgetLegacy.path)
        precondition(remainingCache.count == 13 && remainingLegacy.count == 13)

        let crowded = root.appendingPathComponent("crowded", isDirectory: true)
        try fm.createDirectory(at: crowded, withIntermediateDirectories: true)
        let protectedSource = crowded.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        try Data([6, 7]).write(to: protectedSource)
        let stale = (0..<24).map { _ in crowded.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        ) }
        for file in stale { try Data([9]).write(to: file) }
        let distractors = (0..<340).map { crowded.appendingPathComponent("user-\($0).mov") }
        for file in distractors { try Data([0xCD]).write(to: file) }
        let nested = crowded.appendingPathComponent("nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let nestedOld = nested.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        try Data([2]).write(to: nestedOld)
        let linkedOld = crowded.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        try fm.createSymbolicLink(at: linkedOld, withDestinationURL: victim)
        let hardlinkedOld = crowded.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        try fm.linkItem(at: victim, to: hardlinkedOld)

        let limited = EagleWallpaperMovie.prunePreviousSessionDrafts(
            in: crowded, preserving: protectedSource,
            maximumScannedEntries: 256, maximumRemovals: 1000
        )
        precondition(limited.scanned == 256 && limited.removed <= 24)
        precondition(fm.fileExists(atPath: protectedSource.path))
        precondition(distractors.allSatisfy { fm.fileExists(atPath: $0.path) })
        // This test-only unbounded pass reaches every child to check the type
        // and ownership exclusions even when directory order varies.
        let rest = EagleWallpaperMovie.prunePreviousSessionDrafts(
            in: crowded, preserving: protectedSource,
            maximumScannedEntries: 1000, maximumRemovals: 1000
        )
        precondition(rest.scanned > 320)
        precondition(stale.allSatisfy { !fm.fileExists(atPath: $0.path) })
        precondition(fm.fileExists(atPath: protectedSource.path))
        precondition(fm.fileExists(atPath: linkedOld.path) && fm.fileExists(atPath: hardlinkedOld.path))
        precondition(fm.fileExists(atPath: nestedOld.path) && fm.fileExists(atPath: victim.path))

        let rootAlias = root.appendingPathComponent("crowded-alias", isDirectory: true)
        try fm.createSymbolicLink(at: rootAlias, withDestinationURL: crowded)
        let symlinkRootOld = crowded.appendingPathComponent(
            "EagleWallpaper-\(UUID().uuidString)-\(UUID().uuidString).mov"
        )
        try Data([3]).write(to: symlinkRootOld)
        let refusedRoot = EagleWallpaperMovie.prunePreviousSessionDrafts(
            in: rootAlias, preserving: source
        )
        precondition(refusedRoot.scanned == 0 && refusedRoot.removed == 0)
        precondition(fm.fileExists(atPath: symlinkRootOld.path))
        do {
            _ = try EagleWallpaperMovie.importedCopy(
                from: source, draftsDirectory: rootAlias, legacyDirectory: legacy
            )
            preconditionFailure("Imported into a symbolic-link draft directory")
        } catch EagleWallpaperMovieError.invalidFile {
            precondition(fm.fileExists(atPath: symlinkRootOld.path))
        }

        do {
            let active = try EagleWallpaperMovie.importedCopy(
                from: protectedSource, draftsDirectory: crowded, legacyDirectory: legacy
            )
            _ = EagleWallpaperMovie.prunePreviousSessionDrafts(
                in: crowded, preserving: protectedSource,
                maximumScannedEntries: 1000, maximumRemovals: 1000
            )
            precondition(fm.fileExists(atPath: active.url.path))
            precondition(fm.fileExists(atPath: protectedSource.path))
        }
        print("PASS: bounded import and cleanup, direct regular files only, preserved sources and active leases")
    }
}
