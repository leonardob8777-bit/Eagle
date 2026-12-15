// Internal file selection, originally in FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Combine
import Foundation

nonisolated enum EagleFileClipboardSourceFailure: LocalizedError {
    case sessionChanged

    var errorDescription: String? {
        "VFS source session changed. Copy the file again."
    }
}

nonisolated enum EagleFileClipboardSource {
    case sandbox
    case vfs(reservation: EagleFileBrowserReadReservation)

    /// A VFS source copied before Prepare must not be read as the same path
    /// under a later native session. A sandbox source has no native session.
    func withCurrentSession<T>(failure: T, operation: () -> T) -> T {
        switch self {
        case .sandbox:
            return operation()
        case .vfs(let reservation):
            guard reservation.begin(reservation.generation) else { return failure }
            defer { reservation.end() }
            return operation()
        }
    }
}

nonisolated struct EagleFileClipboardSelection {
    let item: EagleFileClipboardItem
    let source: EagleFileClipboardSource
}

@MainActor
final class EagleFileClipboard: ObservableObject {
    static let shared = EagleFileClipboard()
    @Published private(set) var selection: EagleFileClipboardSelection?
    var item: EagleFileClipboardItem? { selection?.item }

    func set(item: EagleFileClipboardItem, source: EagleFileClipboardSource) {
        selection = EagleFileClipboardSelection(item: item, source: source)
    }

    init() {}
}
