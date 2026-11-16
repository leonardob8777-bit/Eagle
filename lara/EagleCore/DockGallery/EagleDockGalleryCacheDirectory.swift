import Foundation

/// Owns cache-root creation and theme-directory naming outside the screen.
/// Retains the public store's actor context and per-operation manager lookup.
@MainActor
struct EagleDockGalleryCacheDirectory {
    typealias FileManagerProvider = @MainActor @Sendable () -> FileManager

    private let fileManager: FileManagerProvider

    nonisolated init(fileManager: @escaping FileManagerProvider = { FileManager.default }) {
        self.fileManager = fileManager
    }

    func directory(for theme: EagleDockGalleryTheme) throws -> URL {
        guard theme.hasSafeCacheIdentifier else { throw URLError(.badURL) }
        let root = try Self.cacheRoot(fileManager: fileManager())
        try fileManager().createDirectory(at: root, withIntermediateDirectories: true)
        let destination = root.appendingPathComponent("\(theme.id)-v\(theme.version)", isDirectory: true)
        guard EagleDockGalleryCachePath.isDirectChild(destination, of: root) else { throw URLError(.badURL) }
        return destination
    }

    static func cacheRoot(fileManager: FileManager) throws -> URL {
        let base = try fileManager.url(
            for: .cachesDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let root = base.appendingPathComponent("EagleGallery/Dock", isDirectory: true)
        let expected = base.resolvingSymlinksInPath()
            .appendingPathComponent("EagleGallery/Dock", isDirectory: true).standardizedFileURL
        guard base.isFileURL, root.resolvingSymlinksInPath().standardizedFileURL.path == expected.path else {
            throw URLError(.badURL)
        }
        return root
    }
}
