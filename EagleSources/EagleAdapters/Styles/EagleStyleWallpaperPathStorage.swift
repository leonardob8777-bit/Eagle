import Foundation

@MainActor
struct EagleStyleWallpaperPathStorage {
    private enum Key {
        static let paths = "eagle.completeStyles.wallpaperPaths"
        static let legacyPaths = "lara.completeStyles.wallpaperPaths"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() -> [String] {
        if defaults.object(forKey: Key.paths) != nil {
            return defaults.stringArray(forKey: Key.paths) ?? []
        }
        let paths = defaults.stringArray(forKey: Key.legacyPaths) ?? []
        defaults.set(paths, forKey: Key.paths)
        return paths
    }

    func remember(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        var stored = currentPaths()
        for path in paths where !stored.contains(path) {
            stored.append(path)
        }
        defaults.set(stored, forKey: Key.paths)
    }

    func forget(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        var stored = currentPaths()
        stored.removeAll { paths.contains($0) }
        defaults.set(stored, forKey: Key.paths)
    }

    func clear() {
        // Keep an explicit empty value so an old receipt cannot return later.
        defaults.set([String](), forKey: Key.paths)
    }

    private func currentPaths() -> [String] {
        let key = defaults.object(forKey: Key.paths) == nil ? Key.legacyPaths : Key.paths
        return defaults.stringArray(forKey: key) ?? []
    }
}
