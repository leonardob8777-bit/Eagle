import Foundation

/// Keeps the optional Pocket Poster bridge separate from Eagle's access
/// manager. The default roots are the same device containers used previously.
nonisolated enum EaglePocketPosterHelper {
    private struct InstalledApp {
        let executable: String
        let dataFolder: String
    }

    static func installHashes(
        isPhone: Bool,
        dataFolder: String = "/private/var/mobile/Containers/Data/Application",
        bundleFolder: String = "/private/var/containers/Bundle/Application",
        log: (String) -> Void
    ) -> Bool {
        do {
            var bundleIDs = ["com.apple.PosterBoard"]
            if isPhone { bundleIDs.append("com.apple.CarPlayWallpaper") }
            guard let appList = inventory(dataFolder: dataFolder, bundleFolder: bundleFolder, log: log) else {
                return false
            }
            var hashes: [String: String] = [:]
            for bundleID in bundleIDs {
                if let appInfo = appList[bundleID] {
                    hashes[bundleID] = appInfo.dataFolder
                } else {
                    log("Could not find app with bundle ID \(bundleID).")
                    return false
                }
            }
            var pocketPosterID = "com.leemin.Pocket-Poster"
            for (bundleID, info) in appList {
                if info.executable == "Pocket Poster" {
                    pocketPosterID = bundleID
                    break
                } else if info.executable == "LiveContainer" {
                    pocketPosterID = bundleID
                }
            }
            if let pocketPosterFolder = appList[pocketPosterID]?.dataFolder {
                for bundleID in hashes.keys {
                    let fileName = "Nugget" + bundleID.replacingOccurrences(of: "com.apple.", with: "") + "Hash"
                    let content = hashes[bundleID]!
                    let filePath = dataFolder + "/" + pocketPosterFolder + "/Documents/" + fileName
                    try content.write(to: URL(fileURLWithPath: filePath), atomically: true, encoding: .utf8)
                    log("Wrote hash \(content) to \(filePath)")
                }
                return true
            }
            log("Please install Pocket Poster before using Pocket Poster Helper. If you do have Pocket Poster installed, make sure you did not modify the bundle ID. If you installed Pocket Poster inside of LiveContainer, make sure you also did not modify the bundle ID of LiveContainer.")
            return false
        } catch {
            log("Error with Pocket Poster Helper: \(error.localizedDescription)")
            return false
        }
    }

    private static func inventory(
        dataFolder: String,
        bundleFolder: String,
        log: (String) -> Void
    ) -> [String: InstalledApp]? {
        let manager = FileManager.default
        var appList: [String: InstalledApp] = [:]
        do {
            let appData = try manager.contentsOfDirectory(atPath: dataFolder)
            for app in appData {
                if let plist = NSDictionary(contentsOf: URL(fileURLWithPath: dataFolder + "/" + app + "/.com.apple.mobile_container_manager.metadata.plist")),
                   let bundleID = plist["MCMMetadataIdentifier"] as? String {
                    appList[bundleID] = InstalledApp(executable: "", dataFolder: app)
                }
            }

            let appBundles = try manager.contentsOfDirectory(atPath: bundleFolder)
            for app in appBundles {
                let appPath = bundleFolder + "/" + app
                let contents = try manager.contentsOfDirectory(atPath: appPath)
                for item in contents {
                    if item.hasSuffix(".app") {
                        if let plist = NSDictionary(contentsOf: URL(fileURLWithPath: appPath + "/" + item + "/Info.plist")),
                           let bundleID = plist["CFBundleIdentifier"] as? String {
                            let executable = plist["CFBundleExecutable"] as? String ?? ""
                            let dataFolderID = appList[bundleID]?.dataFolder ?? ""
                            appList[bundleID] = InstalledApp(executable: executable, dataFolder: dataFolderID)
                        }
                        break
                    }
                }
            }
        } catch {
            log("Error getting app list: \(error.localizedDescription)")
            return nil
        }
        return appList
    }
}
