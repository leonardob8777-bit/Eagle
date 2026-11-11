import Foundation

struct EagleImportedFont: Identifiable, Codable {
    var id: String { name }
    let name: String
    let path: String
}

struct EagleImportedFontLibrary {
    enum RemovalError: Error {
        case outsideLibrary
    }

    private static let storageKey = "customfonts"
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let root: URL

    init(
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        root: URL? = nil
    ) {
        self.defaults = defaults
        self.fileManager = fileManager
        self.root = (root ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Custom", isDirectory: true)).standardizedFileURL
    }

    func load() -> [EagleImportedFont] {
        guard let storedData = defaults.data(forKey: Self.storageKey),
              let fonts = try? JSONDecoder().decode([EagleImportedFont].self, from: storedData)
        else { return [] }
        let filtered = fonts.filter { fileManager.fileExists(atPath: $0.path) }
        if filtered.count != fonts.count {
            save(filtered)
        }
        return filtered
    }

    func save(_ fonts: [EagleImportedFont]) {
        if let encoded = try? JSONEncoder().encode(fonts) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    func importFont(_ url: URL, into fonts: [EagleImportedFont]) throws -> [EagleImportedFont] {
        _ = try validatedRoot(createIfNeeded: true)
        let destination = root.appendingPathComponent(url.lastPathComponent)
        if !fileManager.fileExists(atPath: destination.path) {
            try fileManager.copyItem(at: url, to: destination)
        }

        let name = url.deletingPathExtension().lastPathComponent
        let font = EagleImportedFont(name: name, path: destination.path)
        guard !fonts.contains(where: { $0.name == name }) else { return fonts }
        let updated = fonts + [font]
        save(updated)
        return updated
    }

    func remove(_ font: EagleImportedFont, from fonts: [EagleImportedFont]) throws -> [EagleImportedFont] {
        let rawURL = URL(fileURLWithPath: font.path).standardizedFileURL
        guard rawURL.deletingLastPathComponent() == root,
              rawURL != root else {
            throw RemovalError.outsideLibrary
        }

        if fileManager.fileExists(atPath: rawURL.path) {
            let resolvedRoot = try validatedRoot(createIfNeeded: false)
            let resolvedURL = rawURL.resolvingSymlinksInPath()
            guard resolvedURL.deletingLastPathComponent() == resolvedRoot,
                  resolvedURL != resolvedRoot else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            let values = try rawURL.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
            ])
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            try fileManager.removeItem(at: rawURL)
        }

        let updated = fonts.filter { $0.path != font.path || $0.name != font.name }
        save(updated)
        return updated
    }

    private func validatedRoot(createIfNeeded: Bool) throws -> URL {
        if !fileManager.fileExists(atPath: root.path), createIfNeeded {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }

        let values = try root.resourceValues(forKeys: [
            .isDirectoryKey,
            .isSymbolicLinkKey,
        ])
        guard values.isDirectory == true,
              values.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return root.resolvingSymlinksInPath()
    }
}
