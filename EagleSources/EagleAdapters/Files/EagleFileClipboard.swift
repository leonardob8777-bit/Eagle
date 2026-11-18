// Internal file selection, originally in FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Combine

@MainActor
final class EagleFileClipboard: ObservableObject {
    static let shared = EagleFileClipboard()
    @Published var item: EagleFileClipboardItem?
    init() {}
}
