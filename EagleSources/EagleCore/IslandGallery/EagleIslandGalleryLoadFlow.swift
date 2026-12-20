import Foundation

nonisolated enum EagleIslandGalleryCatalogSource: Sendable, Equatable {
    case network
    case cache
}

nonisolated struct EagleIslandGalleryCatalogResult<Theme: Sendable>: Sendable {
    let themes: [Theme]
    let source: EagleIslandGalleryCatalogSource
}

nonisolated enum EagleIslandGalleryLoadStatus: Sendable, Equatable {
    case idle
    case fresh
    case cached
    case failed
}

/// Coordinates screen loading and recovery; transport and UI state stay injected.
/// Runs in the caller's task, preserving cancellation and main-actor ordering.
@MainActor
enum EagleIslandGalleryLoadFlow {
    static func load<Theme: Sendable>(
        force: Bool = false,
        readLoading: () -> Bool,
        writeLoading: (Bool) -> Void,
        hasCurrentThemes: () -> Bool,
        fetch: @MainActor (Bool) async throws -> EagleIslandGalleryCatalogResult<Theme>,
        writeThemes: ([Theme]) -> Void,
        writeStatus: (EagleIslandGalleryLoadStatus) -> Void,
        restoreSelection: () -> Void,
        synchronizeSelection: () -> Void
    ) async {
        guard !readLoading() else { return }
        writeLoading(true)
        defer { writeLoading(false) }
        do {
            let result = try await fetch(force)
            guard !Task.isCancelled else { return }
            // A stale disk copy must not replace a newer in-memory collection or
            // the user's current selection after a failed refresh.
            if result.source == .network || !hasCurrentThemes() {
                writeThemes(result.themes)
                restoreSelection()
                synchronizeSelection()
            }
            writeStatus(result.source == .network ? .fresh : .cached)
        } catch {
            if !Task.isCancelled { writeStatus(.failed) }
        }
    }
}
