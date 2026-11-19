import Foundation

nonisolated struct CompleteStyleFileSnapshot: Codable, Sendable {
    let path: String
    let data: Data
}

nonisolated struct CompleteStyleUndoSnapshot: Codable, Sendable {
    let createdAt: Date
    var transactionID: UUID? = nil
    var displayName: String? = nil
    let previousActiveName: String?
    let previousActivePackID: String?
    let previousVisualPackID: String?
    var passcodeFiles: [CompleteStyleFileSnapshot]
    var cardFile: CompleteStyleFileSnapshot?
    var installedWallpaperPaths: [String]
    var changedComponents: [String]
    var wallpaperDirectoriesToRestore: [String]? = nil
    var wallpaperFilesToRestore: [CompleteStyleFileSnapshot]? = nil
    var previousDockCapacity: Int? = nil
    var previousIconThemeNames: [String]? = nil
    var previousIconShape: String? = nil
    var changedLiveConfiguration: Bool? = nil
}
