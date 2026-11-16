// Application display names and container identifiers extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleApplicationNames {
    static func cache(bundleDirectory: String = "/private/var/containers/Bundle/Application") -> [String: String] {
        let fm = FileManager.default
        let bundlepath = bundleDirectory
        guard let apps = try? fm.contentsOfDirectory(atPath: bundlepath) else { return [:] }
        var out: [String: String] = [:]

        for app in apps {
            let apppath = bundlepath + "/" + app
            guard let contents = try? fm.contentsOfDirectory(atPath: apppath) else { continue }
            for item in contents where item.hasSuffix(".app") {
                let infopath = apppath + "/" + item + "/Info.plist"
                guard let plist = NSDictionary(contentsOf: URL(fileURLWithPath: infopath)),
                      let bundleid = plist["CFBundleIdentifier"] as? String else { continue }
                let appname = (plist["CFBundleDisplayName"] as? String) ??
                    (plist["CFBundleName"] as? String) ??
                    (plist["CFBundleExecutable"] as? String) ??
                    bundleid
                out[bundleid] = appname
                break
            }
        }

        return out
    }

    static func bundleName(at path: String) -> String? {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
        for item in contents where item.hasSuffix(".app") {
            let infopath = path + "/" + item + "/Info.plist"
            guard let plist = NSDictionary(contentsOf: URL(fileURLWithPath: infopath)) else { continue }
            return (plist["CFBundleDisplayName"] as? String) ??
                (plist["CFBundleName"] as? String) ??
                (plist["CFBundleExecutable"] as? String)
        }
        return nil
    }

    static func containerIdentifier(at path: String) -> String? {
        let meta = path + "/.com.apple.mobile_container_manager.metadata.plist"
        guard let plist = NSDictionary(contentsOf: URL(fileURLWithPath: meta)) else { return nil }
        return plist["MCMMetadataIdentifier"] as? String
    }
}
