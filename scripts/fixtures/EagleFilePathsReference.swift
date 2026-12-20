import Foundation

// Independent reference for search enumeration and available copy names.
// Keep the filesystem fixtures in verify_file_paths.swift separate from both
// this algorithm and the production EagleFilePaths implementation.
nonisolated enum ReferenceFilePaths {
    static func recsearchsbx(root: String, query: String) -> [EagleFileItem] {
        let fm = FileManager.default
        var out: [EagleFileItem] = []
        guard let en = fm.enumerator(atPath: root) else { return [] }

        for case let name as String in en {
            let full = (root as NSString).appendingPathComponent(name)
            var isdir = ObjCBool(false)
            fm.fileExists(atPath: full, isDirectory: &isdir)

            if name.localizedCaseInsensitiveContains(query) || full.localizedCaseInsensitiveContains(query) {
                out.append(EagleFileItem(path: full, isdir: isdir.boolValue))
            }
        }

        return out
    }

    static func uniquepath(base: String) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: base) { return base }

        let dir = (base as NSString).deletingLastPathComponent
        let file = (base as NSString).lastPathComponent
        let ext = (file as NSString).pathExtension
        let stem = ext.isEmpty ? file : (file as NSString).deletingPathExtension

        var i = 1
        while true {
            let suffix = i == 1 ? " copy" : " copy \(i)"
            let name = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidate = (dir as NSString).appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate) { return candidate }
            i += 1
        }
    }
}
