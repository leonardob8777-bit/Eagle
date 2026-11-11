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
    static func loadGroups() -> [EagleVarCleanGroup] {
        var error: NSError?
        guard let rules = VarCleanBridge.loadRulesNamed("VarCleanRules", in: .main, error: &error) as? [String: Any] else {
            return []
        }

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
                var isdir = ObjCBool(false)
                var issymlink = ObjCBool(false)
                guard VarCleanBridge.probePathExists(probepath, isDirectory: &isdir, isSymlink: &issymlink) else {
                    continue
                }

                let grouppath = (probepath as NSString).deletingLastPathComponent.isEmpty
                    ? "/"
                    : (probepath as NSString).deletingLastPathComponent

                let match = EagleVarCleanMatch(
                    path: probepath,
                    name: (probepath as NSString).lastPathComponent,
                    isdir: isdir.boolValue,
                    issymlink: issymlink.boolValue,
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
