import Combine
import Foundation

/// Preparation, collection refresh and picker access used by the gallery.
@MainActor
final class EagleWallpaperGalleryAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    let isPrepared: () -> Bool
    let canAttemptInstallation: () -> Bool
    let refreshCollections: () -> Bool
    let openPicker: () -> Bool
    let record: (String) -> Void

    static let live = legacy(manager: EagleAccessManager.shared)

    /// Shared presentation rule for the gallery and Compatibility Center.
    static var showsExperimentalInstallation: Bool {
        guard !EaglePosterBoardAccesses.usesLaraRoute else { return false }
        return EaglePosterBoardExperimentPolicy.usesExperimentalRoute(
            ProcessInfo.processInfo.operatingSystemVersion
        )
    }

    init(
        objectWillChange: ObservableObjectPublisher,
        isPrepared: @escaping () -> Bool,
        canAttemptInstallation: @escaping () -> Bool,
        refreshCollections: @escaping () -> Bool,
        openPicker: @escaping () -> Bool,
        record: @escaping (String) -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.isPrepared = isPrepared
        self.canAttemptInstallation = canAttemptInstallation
        self.refreshCollections = refreshCollections
        self.openPicker = openPicker
        self.record = record
    }

    static func legacy(manager: EagleAccessManager) -> EagleWallpaperGalleryAccess {
        EagleWallpaperGalleryAccess(
            objectWillChange: manager.objectWillChange,
            isPrepared: { manager.sbxready },
            canAttemptInstallation: { EaglePosterBoardAccesses.selected.canAttemptAccess },
            refreshCollections: { PosterBoardWriter.refreshCollections() },
            openPicker: { "com.apple.PosterBoard".withCString { launch_app($0) } == 0 },
            record: { globallogger.log($0) }
        )
    }
}
