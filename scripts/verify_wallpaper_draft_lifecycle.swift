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
        print("PASS: bounded import, rejected files, preserved sources, previous-launch cleanup and owned-file removal")
    }
}
