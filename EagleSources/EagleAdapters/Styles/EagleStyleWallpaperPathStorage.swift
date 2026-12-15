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

    func load() throws -> [String] {
        let state = try currentPaths()
        if !state.hasCurrentValue {
            try publish(state.paths)
        }
        return state.paths
    }

    func remember(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        var stored = try currentPaths().paths
        for path in paths where !stored.contains(path) {
            stored.append(path)
        }
        try publish(stored)
    }

    func forget(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        var stored = try currentPaths().paths
        stored.removeAll { paths.contains($0) }
        try publish(stored)
    }

    func clear() throws {
        // Keep an explicit empty value so an old receipt cannot return later.
        _ = try currentPaths()
        try publish([])
    }

    private func currentPaths() throws -> (paths: [String], hasCurrentValue: Bool) {
        if let current = defaults.object(forKey: Key.paths) {
            guard let paths = current as? [String] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return (paths, true)
        }
        if let legacy = defaults.object(forKey: Key.legacyPaths) {
            guard let paths = legacy as? [String] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return (paths, false)
        }
        return ([], false)
    }

    private func publish(_ paths: [String]) throws {
        defaults.set(paths, forKey: Key.paths)
        guard let saved = defaults.object(forKey: Key.paths) as? [String],
              saved == paths else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
