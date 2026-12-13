import Foundation

/// The filesystem and Info.plist details used by JIT's app picker. Discovery
/// stays independent of SpringBoard sessions and native JIT execution.
nonisolated struct EagleJITDiscoveredApp: Equatable, Sendable {
    let name: String
    let bundle: String
    let path: String
    let iconCandidatePaths: [String]
}

nonisolated enum EagleJITAppDiscovery {
    private static let maximumInfoPlistBytes = 4 * 1024 * 1024

    static func scan(
        systemApplications: String = "/Applications",
        userApplications: String = "/var/containers/Bundle/Application",
        fileManager: FileManager = .default
    ) -> [EagleJITDiscoveredApp] {
        var apps: [EagleJITDiscoveredApp] = []
        for path in [systemApplications, userApplications] {
            guard let items = try? fileManager.contentsOfDirectory(atPath: path) else { continue }
            for item in items {
                let itemPath = path + "/" + item
                var isDirectory = ObjCBool(false)
                guard fileManager.fileExists(atPath: itemPath, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                if path == userApplications {
                    guard let nested = try? fileManager.contentsOfDirectory(atPath: itemPath) else { continue }
                    for name in nested {
                        let appPath = itemPath + "/" + name
                        var isAppDirectory = ObjCBool(false)
                        if appPath.hasSuffix(".app"),
                           fileManager.fileExists(atPath: appPath, isDirectory: &isAppDirectory),
                           isAppDirectory.boolValue {
                            apps.append(app(at: appPath))
                        }
                    }
                } else if itemPath.hasSuffix(".app") {
                    apps.append(app(at: itemPath))
                }
            }
        }
        apps.sort { $0.name.lowercased() < $1.name.lowercased() }
        return apps
    }

    private static func app(at path: String) -> EagleJITDiscoveredApp {
        var name = (path as NSString).lastPathComponent
        var bundle = "unknown"
        var candidates: [String] = []
        if let info = readInfoPlist(in: path) {
            if let displayName = info["CFBundleDisplayName"] as? String {
                name = displayName
            } else if let bundleName = info["CFBundleName"] as? String {
                name = bundleName
            }
            if let bundleID = info["CFBundleIdentifier"] as? String {
                bundle = bundleID
            }
            if let icons = info["CFBundleIcons"] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String],
               let iconName = files.last {
                let iconPath = path + "/" + iconName
                candidates = [iconPath, iconPath + "@2x.png", iconPath + ".png"]
            }
        }
        return EagleJITDiscoveredApp(
            name: name, bundle: bundle, path: path, iconCandidatePaths: candidates
        )
    }

    /// An installed app can supply its own Info.plist. The shared regular-file
    /// reader bounds input and rejects symlink swaps before plist parsing.
    private static func readInfoPlist(in appPath: String) -> [String: Any]? {
        let url = URL(fileURLWithPath: appPath, isDirectory: true)
            .appendingPathComponent("Info.plist")
        do {
            let data = try EagleBoundedDownloadedData.read(
                at: url, maximumBytes: maximumInfoPlistBytes
            )
            guard !data.isEmpty else { return nil }
            return try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            ) as? [String: Any]
        } catch {
            return nil
        }
    }
}

/// The picker accepts a background scan only for the latest request while
/// sandbox access remains available.
nonisolated struct EagleJITDiscoveryGeneration {
    private(set) var current = 0

    mutating func begin() -> Int {
        current &+= 1
        return current
    }

    func accepts(_ generation: Int, sandboxReady: Bool) -> Bool {
        sandboxReady && generation == current
    }
}
