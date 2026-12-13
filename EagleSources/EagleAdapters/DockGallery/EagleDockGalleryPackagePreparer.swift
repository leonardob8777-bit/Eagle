import Foundation

/// Owns synchronous package-file preparation at Eagle's image adapter boundary.
/// Downloading and presentation state remain with the caller; diagnostics are injected.
@MainActor
enum EagleDockGalleryPackagePreparer {
    static func prepare(
        _ data: Data,
        theme: EagleDockGalleryTheme,
        destination: URL,
        log: @escaping @Sendable (String) -> Void,
        cancellation: @MainActor () throws -> Void = checkCancellation
    ) throws -> URL {
        try cancellation()
        let archive = try EagleDockGalleryPackageArchive(
            data: data,
            frameCount: theme.frameCount,
            log: log
        )
        let files = archive.files

        let fm = FileManager.default
        let cacheRoot = try EagleDockGalleryCacheDirectory.cacheRoot(fileManager: fm)
        let staging = try EagleDockGalleryStagingDirectory.create(
            beside: destination,
            themeID: theme.id,
            fileManager: fm,
            cacheRoot: cacheRoot
        )
        try EagleDockGalleryCacheCommit.commit(staging: staging, to: destination, fileManager: fm, cacheRoot: cacheRoot) {
            for entry in files {
                try cancellation()
                let frameData = try archive.extract(entry)
                try EagleDockGalleryFrameImage.validate(frameData, theme: theme)
                try EagleDockGalleryFrameWriter.write(frameData, framePath: entry.path, in: staging)
            }
            try cancellation()
            guard EagleDockGalleryPackageCache.isValid(in: staging, theme: theme) else {
                throw URLError(.cannotDecodeContentData)
            }
        }
        return destination
    }

    private static func checkCancellation() throws {
        try Task.checkCancellation()
    }
}
