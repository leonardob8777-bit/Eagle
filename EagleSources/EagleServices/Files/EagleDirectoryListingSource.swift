// Directory read routing extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleDirectoryListingSource {
    @MainActor
    static func live(item: EagleFileItem, readsSandbox: Bool) -> EagleDirectoryListing {
        list(
            item: item,
            readsSandbox: readsSandbox,
            listSandbox: sandbox,
            isVFSReady: { EagleFileManagerAccess.live.isVFSReady },
            listVFS: { EagleFileManagerAccess.live.list(at: $0) }
        )
    }

    static func browser(
        item: EagleFileItem,
        readsSandbox: Bool,
        snapshot: EagleFileBrowserReadSnapshot
    ) -> EagleDirectoryListing {
        list(
            item: item,
            readsSandbox: readsSandbox,
            listSandbox: sandbox,
            isVFSReady: { snapshot.isVFSReady },
            listVFS: { path in
                switch snapshot.engine.listDirectory(path: path) {
                case .listed(let entries):
                    return entries.map { (name: $0.name, isDir: $0.isDirectory) }
                case .failed:
                    return nil
                }
            }
        )
    }

    private static func sandbox(_ item: EagleFileItem) -> EagleDirectoryListing {
        EagleSandboxDirectoryListing.list(
            item: item,
            displayMode: {
                let saved = UserDefaults.standard.string(forKey: "selectedFMAppsDisplayMode") ?? ""
                return EagleFileManagerAppsDisplayMode(rawValue: saved) ?? .appName
            },
            applicationNames: { EagleApplicationNames.cache() },
            applicationName: { EagleApplicationNames.bundleName(at: $0) },
            containerIdentifier: { EagleApplicationNames.containerIdentifier(at: $0) }
        )
    }

    static func list(
        item: EagleFileItem,
        readsSandbox: Bool,
        listSandbox: (EagleFileItem) -> EagleDirectoryListing,
        isVFSReady: () -> Bool,
        listVFS: (String) -> [(name: String, isDir: Bool)]?
    ) -> EagleDirectoryListing {
        guard item.isdir else { return EagleDirectoryListing(items: [], empty: "Not a directory.") }
        if readsSandbox {
            return listSandbox(item)
        }
        guard isVFSReady() else {
            return EagleDirectoryListing(items: [], empty: "VFS not ready.")
        }
        guard let entries = listVFS(item.path) else {
            return EagleDirectoryListing(items: [], empty: "Unable to list directory.")
        }

        let items = entries.map { entry in
            let full = item.path == "/" ? "/" + entry.name : item.path + "/" + entry.name
            return EagleFileItem(path: full, isdir: entry.isDir)
        }
        return EagleDirectoryListing(items: items, empty: items.isEmpty ? "Directory is empty." : nil)
    }
}
