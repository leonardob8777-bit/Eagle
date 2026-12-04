// File-browser data extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated struct EagleFileClipboardItem {
    let path: String
    let isdir: Bool
    let name: String
}

nonisolated struct EagleFileMessage: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

nonisolated struct EagleDirectoryListing: Sendable {
    let items: [EagleFileItem]
    let empty: String?
}
