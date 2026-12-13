import Foundation

nonisolated enum EagleIconThemeCatalog {
    struct Entry: Equatable {
        let name: String
        let iconCount: Int
    }

    static func load(in directory: URL, fileManager: FileManager = .default) -> [Entry] {
        let contents = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { theme in
            theme.hasDirectoryPath &&
                !theme.lastPathComponent.hasPrefix(".theme-import-") &&
                !theme.lastPathComponent.hasPrefix(".theme-previous-")
        }.map { theme in
            let icons = (try? fileManager.contentsOfDirectory(at: theme, includingPropertiesForKeys: nil)) ?? []
            let count = icons.filter { $0.pathExtension.lowercased() == "png" }.count
            return Entry(name: theme.lastPathComponent, iconCount: count)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func retainedSelection(_ names: [String], availableNames: [String]) -> [String] {
        let available = Set(availableNames)
        return names.filter { available.contains($0) }
    }
}
