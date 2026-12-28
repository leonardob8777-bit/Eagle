import Foundation

extension PosterBoardWriter {
    /// Separate from the saved-UUID/.Trash importer. The prepared Lara route
    /// uses direct exclusive moves, durable receipts and owned quarantine.
    nonisolated static func installWithPreparedLara(
        descriptor: URL, provider: String, store: EagleLaraPosterBoardStore
    ) throws -> PosterBoardInstallResult {
        try store.install(descriptor: descriptor, provider: provider)
    }
}
