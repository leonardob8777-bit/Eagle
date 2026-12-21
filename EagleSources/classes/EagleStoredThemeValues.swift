import Foundation

/// Treat saved preferences as untrusted input without changing valid settings.
nonisolated enum EagleStoredThemeValues {
    /// A Dock request above six may have changed SpringBoard even if its call failed.
    /// Keep this separate from the 4–6 picker value, which is only a selection.
    static let extendedDockMayBeActiveKey = "eagle.dock.extendedRequestMayBeActive"

    static func flags(_ raw: Int) -> UInt32 {
        UInt32(exactly: raw) ?? 0
    }

    static func intensity(_ raw: Double) -> Double {
        min(max(raw.isFinite ? raw : 0.72, 0), 1)
    }

    static func dockPreviewCapacity(_ raw: Int) -> Int {
        [4, 5, 6].contains(raw) ? raw : 5
    }

    static func dockUndoCapacity(defaults: UserDefaults = .standard) -> Int? {
        guard !defaults.bool(forKey: extendedDockMayBeActiveKey) else { return nil }
        return defaults.object(forKey: "eagle.dock.capacity") as? Int ?? 4
    }

    static func sceneDockCapacity(_ requested: Int?, extendedMayBeActive: Bool) -> Int? {
        guard !extendedMayBeActive, let requested, (4...6).contains(requested) else {
            return nil
        }
        return requested
    }
}
