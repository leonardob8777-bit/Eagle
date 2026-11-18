import Darwin
import Foundation

// Extracted from the inherited VarClean screen; rule and probe semantics are preserved.
nonisolated struct EagleVarCleanMatch: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let isdir: Bool
    let issymlink: Bool
    var isselected: Bool

    var id: String { path }
}

nonisolated struct EagleVarCleanGroup: Identifiable, Hashable, Sendable {
    let path: String
    var items: [EagleVarCleanMatch]

    var id: String { path }
}

nonisolated enum EagleVarCleanDiscovery {
    static func loadGroups(
        rules: [String: Any] = EagleVarCleanRuleSource.loadRules(named: "VarCleanRules", in: .main),
        probe: (String) -> (isdir: Bool, issymlink: Bool)? = EagleVarCleanRuleSource.probePath
    ) -> [EagleVarCleanGroup] {
        var grouped: [String: [EagleVarCleanMatch]] = [:]
        var seenpaths = Set<String>()
        var direntriescache: [String: [String]] = [:]
        let sortedrulepaths = rules.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        for basepath in sortedrulepaths {
            guard let rule = rules[basepath] as? [String: Any],
                  let blacklist = rule["blacklist"] as? [Any] else {
                continue
            }

            for probepath in probePaths(
                for: basepath,
                blacklist: blacklist,
                seenpaths: &seenpaths,
                direntriescache: &direntriescache
            ) {
                guard let attributes = probe(probepath) else {
                    continue
                }

                let grouppath = (probepath as NSString).deletingLastPathComponent.isEmpty
                    ? "/"
                    : (probepath as NSString).deletingLastPathComponent

                let match = EagleVarCleanMatch(
                    path: probepath,
                    name: (probepath as NSString).lastPathComponent,
                    isdir: attributes.isdir,
                    issymlink: attributes.issymlink,
                    isselected: false
                )
                grouped[grouppath, default: []].append(match)
            }
        }

        let sortedgroups = grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return sortedgroups.map { grouppath in
            let items = (grouped[grouppath] ?? [])
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return EagleVarCleanGroup(path: grouppath, items: items)
        }
    }

    private static func probePaths(
        for basepath: String,
        blacklist: [Any],
        seenpaths: inout Set<String>,
        direntriescache: inout [String: [String]]
    ) -> [String] {
        var out: [String] = []

        for entry in blacklist {
            if let name = entry as? String, !name.isEmpty {
                let probepath = (basepath as NSString).appendingPathComponent(name)
                if seenpaths.insert(probepath).inserted {
                    out.append(probepath)
                }
                continue
            }

            guard let condition = entry as? [String: Any],
                  let matchtype = condition["match"] as? String,
                  matchtype == "regexp",
                  let pattern = condition["name"] as? String,
                  let regex = try? NSRegularExpression(pattern: pattern) else {
                continue
            }

            let entries = directoryEntries(atpath: basepath, cache: &direntriescache)
            for name in entries where regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil {
                let probepath = (basepath as NSString).appendingPathComponent(name)
                if seenpaths.insert(probepath).inserted {
                    out.append(probepath)
                }
            }
        }

        return out
    }

    private static func directoryEntries(atpath path: String, cache: inout [String: [String]]) -> [String] {
        if let cached = cache[path] {
            return cached
        }

        let entries = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        cache[path] = entries
        return entries
    }
}

/// Swift replacement for the old JSON loader and filesystem probe bridge.
nonisolated enum EagleVarCleanRuleSource {
    static func loadRules(named name: String, in bundle: Bundle) -> [String: Any] {
        guard let path = bundle.path(forResource: name, ofType: "json"),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.mutableContainers]),
              let rules = value as? [String: Any] else {
            return [:]
        }
        return rules
    }

    static func probePath(_ path: String) -> (isdir: Bool, issymlink: Bool)? {
        guard !path.isEmpty else { return nil }
        var info = stat()
        if path.withCString({ lstat($0, &info) }) == 0 {
            return ((info.st_mode & S_IFMT) == S_IFDIR,
                    (info.st_mode & S_IFMT) == S_IFLNK)
        }
        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            return (isDirectory.boolValue, false)
        }
        return path.withCString({ Darwin.access($0, F_OK) }) == 0 ? (false, false) : nil
    }
}
