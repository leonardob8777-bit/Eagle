import Foundation

/// Keeps legacy TelephonyUI priority and admits one uniquely validated newer
/// cache generation when no legacy directory is present.
nonisolated enum EaglePasscodeTelephonyCache {
    static let versions = [
        "TelephonyUI-15", "TelephonyUI-14", "TelephonyUI-13", "TelephonyUI-12",
        "TelephonyUI-11", "TelephonyUI-10", "TelephonyUI-9", "TelephonyUI-8"
    ]
    static let cachesRoot = "/var/mobile/Library/Caches"

    /// Diagnostic metadata only. A generation number never identifies the
    /// consuming OS or grants permission to write that directory.
    static func recordInventory(
        listNames: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) },
        directoryExists: (String) -> Bool = { path in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
        },
        record: (String) -> Void
    ) {
        guard let names = listNames(cachesRoot), names.count <= 1_024 else {
            record("available=0 reason=unreadable-or-oversized")
            return
        }
        let candidates = names.filter { name in
            guard name.utf8.count <= 64, name.hasPrefix("TelephonyUI-"),
                  let generation = Int(name.dropFirst("TelephonyUI-".count)),
                  generation >= 8 else { return false }
            return name == "TelephonyUI-\(generation)"
        }.sorted()
        guard candidates.count <= 64 else {
            record("available=0 reason=too-many-candidates")
            return
        }
        record("available=1 candidates=\(candidates.count)")
        for name in candidates {
            record("name=\(name) directory=\(directoryExists(cachesRoot + "/" + name))")
        }
    }

    /// A newer cache name is a candidate, never authority to write. Discovery
    /// is limited to immediate numeric TelephonyUI folders. If more than one
    /// new folder has a complete coherent digit set, leave the choice to a
    /// future device-specific diagnosis instead of guessing.
    static func newerCandidatePaths(
        at root: String = cachesRoot,
        listNames: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) }
    ) -> [String] {
        guard let names = listNames(root), names.count <= 1_024 else { return [] }
        let candidates = names.compactMap { name -> (Int, String)? in
            guard name.utf8.count <= 64,
                  name.hasPrefix("TelephonyUI-"),
                  let number = Int(name.dropFirst("TelephonyUI-".count)),
                  number >= 16,
                  name == "TelephonyUI-\(number)" else { return nil }
            return (number, "\(root)/\(name)")
        }
        guard candidates.count <= 64 else { return [] }
        return candidates.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    static func uniqueNewerCache(
        at root: String = cachesRoot,
        listNames: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) },
        directoryExists: (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        },
        isComplete: (String) -> Bool = { EaglePasscodeTargets.isCompleteCandidate(at: $0) }
    ) -> String? {
        let candidates = newerCandidatePaths(at: root, listNames: listNames)
        var selected: String?
        for path in candidates where directoryExists(path) && isComplete(path) {
            guard selected == nil else { return nil }
            selected = path
        }
        return selected
    }

    static func resolve(
        directoryExists: (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        },
        newerCache: () -> String? = { uniqueNewerCache() },
        record: (String) -> Void
    ) -> String? {
        for version in versions {
            let path = "\(cachesRoot)/\(version)"
            if directoryExists(path) {
                record("TelephonyUI cache: \(path)")
                return path
            }
        }
        if let path = newerCache() {
            record("TelephonyUI cache: \(path) [complete candidate]")
            return path
        }
        return nil
    }
}
