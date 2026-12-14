import Darwin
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
    // Keep imported copies within the same limit used when a font is applied.
    static let maximumFontBytes = 64 * 1024 * 1024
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
        if try !hasSafeExistingDestination(at: destination) {
            try EagleBoundedDownloadedData.copyLocalFile(
                url, to: destination, maximumBytes: Self.maximumFontBytes
            )
        }

        let name = url.deletingPathExtension().lastPathComponent
        let font = EagleImportedFont(name: name, path: destination.path)
        guard !fonts.contains(where: { $0.name == name }) else { return fonts }
        let updated = fonts + [font]
        save(updated)
        return updated
    }

    /// A legacy copy may already occupy the name. Reuse only a bounded,
    /// ordinary file; never replace a collision or follow an alias to it.
    private func hasSafeExistingDestination(at destination: URL) throws -> Bool {
        var named = stat()
        guard Darwin.lstat(destination.path, &named) == 0 else {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadUnknown)
        }
        guard (named.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              named.st_nlink == 1,
              named.st_size > 0 else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        guard named.st_size <= Self.maximumFontBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }

        let descriptor = Darwin.open(
            destination.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
        )
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { _ = Darwin.close(descriptor) }
        var opened = stat()
        guard Darwin.fstat(descriptor, &opened) == 0,
              (opened.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              opened.st_nlink == 1,
              opened.st_dev == named.st_dev,
              opened.st_ino == named.st_ino,
              opened.st_size == named.st_size else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return true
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
