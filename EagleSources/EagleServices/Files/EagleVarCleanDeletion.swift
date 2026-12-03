import Darwin
import Foundation

/// Executes only the paths selected after VarClean's existing confirmation.
nonisolated enum EagleVarCleanDeletion {
    struct Result {
        let deletedCount: Int
        let failures: [String]
    }

    /// The bundled rules include direct children of /var such as Library and
    /// etc. Removing one of those can erase system data, even when it matched
    /// a residue rule. Keep deeper, individually named matches available.
    static func mayRemoveSelectedPath(_ path: String) -> Bool {
        guard path.hasPrefix("/"),
              URL(fileURLWithPath: path).standardizedFileURL.path == path else { return false }
        let components = path.split(separator: "/")
        if components.first == "var", components.count <= 2 { return false }
        if components.starts(with: ["private", "var"]), components.count <= 3 { return false }
        guard components.count > 1 else { return false }
        let normalized = path.hasPrefix("/private/var/")
            ? String(path.dropFirst("/private".count)) : path
        let protectedRoots: Set<String> = [
            "/var/mobile", "/var/mobile/Library", "/var/mobile/Library/Preferences",
            "/var/mobile/Media", "/var/root", "/var/root/Library",
            "/var/containers", "/var/containers/Bundle"
        ]
        return !protectedRoots.contains(normalized)
    }

    private static func existsIncludingDanglingSymlink(_ path: String) -> Bool {
        var info = stat()
        return path.withCString { lstat($0, &info) == 0 }
    }

    private static func ancestorsDoNotRedirect(_ path: String) -> Bool {
        var ancestor = ""
        for component in path.split(separator: "/").dropLast() {
            ancestor += "/\(component)"
            var info = stat()
            guard ancestor.withCString({ lstat($0, &info) }) == 0 else { return false }
            let kind = info.st_mode & S_IFMT
            if kind == S_IFLNK {
                // Apple's /var alias is expected. No other parent symlink may
                // redirect a matched name into an unrelated tree.
                guard ancestor == "/var",
                      let target = try? FileManager.default.destinationOfSymbolicLink(atPath: ancestor),
                      target == "private/var" || target == "/private/var" else { return false }
            } else if kind != S_IFDIR {
                return false
            }
        }
        return true
    }

    static func delete(
        selectedPaths: [String],
        allowedPaths: Set<String>? = nil,
        ancestorsSafe: (String) -> Bool = ancestorsDoNotRedirect,
        exists: (String) -> Bool = existsIncludingDanglingSymlink,
        remove: (String) throws -> Void = { try FileManager.default.removeItem(atPath: $0) }
    ) -> Result {
        // Recheck the signed, bundled rules at action time. A stale or forged
        // UI selection must never turn this into an arbitrary path remover.
        let currentMatches = allowedPaths ?? Set(
            EagleVarCleanDiscovery.loadGroups().flatMap { $0.items.map(\.path) }
        )
        let paths = Set(selectedPaths).sorted {
            $0.count == $1.count ? $0 < $1 : $0.count > $1.count
        }
        var deletedCount = 0
        var failures: [String] = []

        for path in paths {
            guard mayRemoveSelectedPath(path), currentMatches.contains(path), ancestorsSafe(path) else {
                failures.append("\(path): protected, redirected or no longer matched by VarClean rules")
                continue
            }
            do {
                if exists(path) {
                    try remove(path)
                    deletedCount += 1
                }
            } catch {
                failures.append("\(path): \(error.localizedDescription)")
            }
        }
        return Result(deletedCount: deletedCount, failures: failures)
    }
}
