import Foundation

/// Preparation, collection refresh and picker access used by the gallery.
@MainActor
struct EagleWallpaperGalleryAccess {
    let isPrepared: () -> Bool
    let refreshCollections: () -> Bool
    let openPicker: () -> Bool
    let record: (String) -> Void

    static let live = legacy(manager: laramgr.shared)

    static func legacy(manager: laramgr) -> EagleWallpaperGalleryAccess {
        EagleWallpaperGalleryAccess(
            isPrepared: { manager.sbxready },
            refreshCollections: { PosterBoardWriter.refreshCollections() },
            openPicker: { "com.apple.PosterBoard".withCString { launch_app($0) } == 0 },
            record: { globallogger.log($0) }
        )
    }
}
