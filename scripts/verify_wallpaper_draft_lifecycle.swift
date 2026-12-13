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
        print("PASS: bounded import, rejected files, previous-launch cleanup, retained lease and owned-file removal")
    }
}
