// Collection rules extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleFileSortOrder: String, CaseIterable, Sendable {
    case az
    case za
}

nonisolated enum EagleFileCollection {
    static func visible(
        all: [EagleFileItem],
        query: String,
        showsHiddenFiles: Bool,
        sort: EagleFileSortOrder,
        recursiveSearch: ((String) -> [EagleFileItem])?
    ) -> [EagleFileItem] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [EagleFileItem]

        if !normalizedQuery.isEmpty, let recursiveSearch {
            items = recursiveSearch(normalizedQuery)
        } else if !normalizedQuery.isEmpty {
            items = all.filter {
                $0.display.localizedCaseInsensitiveContains(normalizedQuery) ||
                    $0.path.localizedCaseInsensitiveContains(normalizedQuery)
            }
        } else {
            items = all
        }

        if normalizedQuery.isEmpty && !showsHiddenFiles {
            items = items.filter { !$0.name.hasPrefix(".") }
        }

        switch sort {
        case .az:
            items.sort { $0.display.localizedCaseInsensitiveCompare($1.display) == .orderedAscending }
        case .za:
            items.sort { $0.display.localizedCaseInsensitiveCompare($1.display) == .orderedDescending }
        }

        return items
    }

    static func emptyMessage(
        shown: [EagleFileItem],
        all: [EagleFileItem],
        query: String,
        showsHiddenFiles: Bool,
        fallback: String?
    ) -> String? {
        guard shown.isEmpty else { return nil }
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedQuery.isEmpty { return "No matching items." }
        if !showsHiddenFiles && !all.isEmpty { return "No visible items. Enable hidden files to show dotfiles." }
        return fallback ?? "Directory is empty."
    }
}
