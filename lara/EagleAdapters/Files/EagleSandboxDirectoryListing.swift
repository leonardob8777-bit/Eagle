// Sandbox directory presentation extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleSandboxDirectoryListing {
    static func list(
        item: EagleFileItem,
        displayMode: () -> EagleFileManagerAppsDisplayMode,
        applicationNames: () -> [String: String],
        applicationName: (String) -> String?,
        containerIdentifier: (String) -> String?,
        fileManager: FileManager = .default,
        bundleDirectories: [String] = [
            "/private/var/containers/Bundle/Application",
            "/var/containers/Bundle/Application"
        ]
    ) -> EagleDirectoryListing {
        let fm = fileManager
        var isdir = ObjCBool(false)
        let exists = fm.fileExists(atPath: item.path, isDirectory: &isdir)
        guard exists, isdir.boolValue else {
            return EagleDirectoryListing(items: [], empty: "Directory no longer exists.")
        }
        guard fm.isReadableFile(atPath: item.path) else {
            return EagleDirectoryListing(items: [], empty: "Cannot list directory (missing permissions).")
        }

        do {
            let names = try fm.contentsOfDirectory(atPath: item.path)
            let mode = displayMode()
            let bundledirs = bundleDirectories
            var appnames: [String: String] = [:]

            if mode == .appName {
                appnames = applicationNames()
            }

            let items = names.map { name in
                let full = item.path == "/" ? "/" + name : item.path + "/" + name
                var isdir = ObjCBool(false)
                fm.fileExists(atPath: full, isDirectory: &isdir)
                var display = name
                var isApp = false
                var appUDID = ""

                if mode != .UUID, isdir.boolValue {
                    if bundledirs.contains(item.path), mode == .appName {
                        display = applicationName(full) ?? name
                        isApp = true
                        appUDID = name
                    } else if let bundleid = containerIdentifier(full) {
                        switch mode {
                        case .appName:
                            display = appnames[bundleid] ?? bundleid
                            isApp = true
                            appUDID = name
                        case .bundleID:
                            display = bundleid
                        case .UUID:
                            break
                        }
                    }
                }

                return EagleFileItem(path: full, isdir: isdir.boolValue, display: display, isApp: isApp, appUDID: appUDID)
            }

            return EagleDirectoryListing(items: items, empty: items.isEmpty ? "Directory is empty." : nil)
        } catch {
            let err = error as NSError
            if err.domain == NSCocoaErrorDomain && err.code == NSFileReadNoPermissionError {
                return EagleDirectoryListing(items: [], empty: "Cannot list directory (missing permissions).")
            }
            return EagleDirectoryListing(items: [], empty: "Unable to list directory: \(err.localizedDescription)")
        }
    }
}
