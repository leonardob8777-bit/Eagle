import CryptoKit
import Foundation
import ObjectiveC

nonisolated enum PosterBoardWriter {
    private static let installLock = NSLock()
    static let collectionsExtension = EagleTendiesProvider.collections
    static let mercuryExtension = EagleTendiesProvider.mercury
    static let photosExtension = EagleTendiesProvider.photos

    @discardableResult
    static func install(
        descriptor: URL,
        extensionIdentifier: String = collectionsExtension,
        preserveDescriptorName: Bool = false
    ) throws -> PosterBoardInstallResult {
        // Every route below uses the same app-owned .Trash bridge. A second
        // import must not remove that bridge while the first move is active.
        guard installLock.try() else {
            log("(wallpaper) PosterBoard import is already running")
            throw AnimatedWallpaperError.installationFailed
        }
        defer { installLock.unlock() }
        let fm = FileManager.default
        // With Eagle prepared, PosterBoard's container is read on the device (and its UUID saved).
        // Otherwise the saved UUID is used, as Coconut and Pocket Poster do: a write-only route that
        // never reads PosterBoard's container.
        let liveContainerID = EaglePosterBoardUUID.discoverAndSave()
        let savedRouteAllowed = EaglePosterBoardUUID.supportsSavedUUID()
        guard let containerID = liveContainerID ?? (savedRouteAllowed ? EaglePosterBoardUUID.saved : nil) else {
            throw AnimatedWallpaperError.posterBoardNotFound
        }
        let canReadContainer = liveContainerID != nil
        log(canReadContainer
            ? "(wallpaper) Eagle resolved the PosterBoard container on-device"
            : "(wallpaper) using the saved PosterBoard UUID (write-only route)")

        let sourceFingerprint = try descriptorFingerprint(at: descriptor)

        let version = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 17 ? "61" : "59"
        let target = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application")
            .appendingPathComponent(containerID, isDirectory: true)
            .appendingPathComponent("Library/Application Support/PRBPosterExtensionDataStore", isDirectory: true)
            .appendingPathComponent(version, isDirectory: true)
            .appendingPathComponent("Extensions", isDirectory: true)
            .appendingPathComponent(extensionIdentifier, isDirectory: true)
            .appendingPathComponent("descriptors", isDirectory: true)

        let destinationName = preserveDescriptorName
            ? descriptor.lastPathComponent
            : UUID().uuidString.uppercased()
        let destination = target.appendingPathComponent(destinationName, isDirectory: true)

        guard canReadContainer else {
            // Saved-UUID route: nothing in PosterBoard's container can be checked beforehand.
            try importThroughEagleBridge(
                descriptor: descriptor,
                destination: destination,
                targetDirectory: target,
                expectedFingerprint: sourceFingerprint,
                canVerify: false
            )
            return PosterBoardInstallResult(destination: destination, wasCreated: true)
        }

        guard fm.fileExists(atPath: target.deletingLastPathComponent().path) else {
            throw AnimatedWallpaperError.posterBoardUnavailable
        }

        try fm.createDirectory(at: target, withIntermediateDirectories: true)

        if fm.fileExists(atPath: destination.path) {
            let existingFingerprint = try descriptorFingerprint(at: destination)
            guard existingFingerprint == sourceFingerprint else {
                throw AnimatedWallpaperError.descriptorAlreadyExists
            }
            // Older Eagle builds copied descriptors directly. Re-import an
            // identical entry through the bridge so PosterBoard receives the
            // filesystem move it uses to discover a new descriptor.
            try fm.removeItem(at: destination)
            do {
                try importThroughEagleBridge(
                    descriptor: descriptor,
                    destination: destination,
                    targetDirectory: target,
                    expectedFingerprint: sourceFingerprint
                )
                return PosterBoardInstallResult(destination: destination, wasCreated: true)
            } catch {
                try? fm.copyItem(at: descriptor, to: destination)
                throw error
            }
        }

        try importThroughEagleBridge(
            descriptor: descriptor,
            destination: destination,
            targetDirectory: target,
            expectedFingerprint: sourceFingerprint
        )
        return PosterBoardInstallResult(destination: destination, wasCreated: true)
    }

    @MainActor
    static func refreshCollections() -> Bool {
        let flagsWritten = requestPosterBoardRefresh()
        var languageRefreshRequested = false
        let languageSelector = NSSelectorFromString("setLanguage:")

        if #available(iOS 18.0, *),
           let language = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first,
           let settingsUtilities = objc_getClass("IPSettingsUtilities") as? NSObject,
           settingsUtilities.responds(to: languageSelector) {
            // setLanguage: returns void on some builds, so a nil perform result
            // does not mean the selector was not invoked.
            _ = settingsUtilities.perform(
                languageSelector,
                with: language
            )
            languageRefreshRequested = true
        }

        return flagsWritten || languageRefreshRequested
    }

    /// Matches Nugget's current PosterBoard refresh request. Preserve every
    /// existing preference and update only the two cache/file-protection flags.
    private static func requestPosterBoardRefresh() -> Bool {
        guard let containerID = posterBoardContainerID() else { return false }

        let preferences = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application")
            .appendingPathComponent(containerID, isDirectory: true)
            .appendingPathComponent("Library/Preferences/com.apple.PosterBoard.unprotectedUserDefaults.plist")

        do {
            try writeRefreshPreferences(at: preferences)
            log("(wallpaper) requested PosterBoard cache and file-protection refresh")
            return true
        } catch {
            log("(wallpaper) PosterBoard refresh request failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func writeRefreshPreferences(
        at preferences: URL,
        read: (URL) throws -> Data = { try Data(contentsOf: $0) },
        write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    ) throws {
        let existing: Data?
        do {
            existing = try read(preferences)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            error.code == NSFileReadNoSuchFileError {
            // A dangling link can fail to read even though the entry exists.
            let entryExists: Bool
            do {
                _ = try FileManager.default.attributesOfItem(atPath: preferences.path)
                entryExists = true
            } catch let metadataError as NSError where metadataError.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(metadataError.code) {
                entryExists = false
            }
            guard !entryExists else { throw error }
            existing = nil
        }
        var values: [String: Any] = [:]
        var format: PropertyListSerialization.PropertyListFormat = .binary
        if let existing {
            guard let dictionary = try PropertyListSerialization.propertyList(
                from: existing, options: [], format: &format
            ) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            values = dictionary
        }
        values["PBF_LOCALE_DID_CHANGE"] = false
        values["PBF_RESET_FILE_PROTECTIONS"] = true
        let encoded = try PropertyListSerialization.data(
            fromPropertyList: values,
            format: format == .openStep ? .binary : format,
            options: 0
        )
        try write(encoded, preferences)
    }

    /// Finish the copy in a private directory before moving it into the import path.
    private static func withStagedDescriptor<T>(
        descriptor: URL,
        destinationName: String,
        documents: URL,
        operation: (URL) throws -> T
    ) throws -> T {
        let fm = FileManager.default
        let root = documents.appendingPathComponent(".eagle-poster-staging-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let copy = root.appendingPathComponent("descriptor", isDirectory: true)
        try fm.copyItem(at: descriptor, to: copy)
        let staging = documents.appendingPathComponent(destinationName, isDirectory: true)
        try fm.moveItem(at: copy, to: staging)
        defer { try? fm.removeItem(at: staging) }
        return try operation(staging)
    }

    private static func descriptorFingerprint(at descriptor: URL) throws -> DescriptorFingerprint {
        let descriptor = descriptor.resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        let requiredFiles = [
            "com.apple.posterkit.provider.descriptor.identifier",
            "com.apple.posterkit.role.identifier",
            "providerInfo.plist"
        ]
        guard requiredFiles.allSatisfy({
            fm.fileExists(atPath: descriptor.appendingPathComponent($0).path)
        }),
        fm.fileExists(atPath: descriptor.appendingPathComponent("versions", isDirectory: true).path),
        let enumerator = fm.enumerator(
            at: descriptor,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw AnimatedWallpaperError.invalidDescriptor
        }

        var files: [DescriptorFileFingerprint] = []
        for case let file as URL in enumerator {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { continue }
            let file = file.resolvingSymlinksInPath().standardizedFileURL
            let relativePath = String(file.path.dropFirst(descriptor.path.count + 1))
            files.append(DescriptorFileFingerprint(
                relativePath: relativePath,
                byteCount: UInt64(max(values.fileSize ?? 0, 0)),
                sha256: try sha256(of: file)
            ))
        }
        files.sort { $0.relativePath < $1.relativePath }
        guard files.count >= 4, files.reduce(UInt64(0), { $0 + $1.byteCount }) > 64 else {
            throw AnimatedWallpaperError.invalidDescriptor
        }
        return DescriptorFingerprint(files: files)
    }

    /// Adapted from Pocket Poster's GPL-3.0 `SymHandler`/`applyTendies`
    /// implementation: https://github.com/leminlimez/Pocket-Poster
    /// Pocket Poster imports descriptors by moving them through a `.Trash`
    /// symlink aimed at PosterBoard's descriptor store. Eagle can resolve that
    /// store on-device after Eagle opens temporary access, so the same proven
    /// import path can run without a PC or a separately supplied app hash.
    private static func importThroughEagleBridge(
        descriptor: URL,
        destination: URL,
        targetDirectory: URL,
        expectedFingerprint: DescriptorFingerprint,
        canVerify: Bool = true
    ) throws {
        let fm = FileManager.default
        let documents = ProcessInfo.processInfo.environment["LC_HOME_PATH"]
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("Documents", isDirectory: true) }
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let documents else {
            throw AnimatedWallpaperError.installationFailed
        }

        let bridge = documents.appendingPathComponent(".Trash", isDirectory: false)
        var bridgeCreated = false
        var importCompleted = false
        var importAttempted = false

        defer {
            // The saved-UUID route cannot see the destination, so there is nothing it may remove.
            if importAttempted && !importCompleted && canVerify {
                try? fm.removeItem(at: destination)
            }
            if bridgeCreated {
                try? fm.removeItem(at: bridge)
            }
        }

        if let attributes = try? fm.attributesOfItem(atPath: bridge.path) {
            guard attributes[.type] as? FileAttributeType == .typeSymbolicLink else {
                throw AnimatedWallpaperError.installationFailed
            }
            try fm.removeItem(at: bridge)
        }

        try fm.createSymbolicLink(
            at: bridge,
            withDestinationURL: targetDirectory
        )
        bridgeCreated = true

        try withStagedDescriptor(
            descriptor: descriptor, destinationName: destination.lastPathComponent,
            documents: documents
        ) { staging in
            var resultingURL: NSURL?
            importAttempted = true
            try fm.trashItem(at: staging, resultingItemURL: &resultingURL)

            guard canVerify else {
                // iOS may report a move to the app's ordinary trash: when it names a destination, it must
                // be PosterBoard's (Coconut's check). The same folder can appear as /var or /private/var.
                if let resultingURL {
                    func comparable(_ url: URL) -> String {
                        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
                        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
                    }
                    let actual = comparable(resultingURL as URL)
                    guard actual == comparable(destination) || actual.contains("/PRBPosterExtensionDataStore/") else {
                        throw AnimatedWallpaperError.installationFailed
                    }
                }
                // Without access the copy cannot be read back; like Coconut, a clean move is the result.
                importCompleted = true
                log("(wallpaper) saved-UUID route moved \(destination.lastPathComponent) into PosterBoard")
                return
            }

            guard fm.fileExists(atPath: destination.path) else {
                throw AnimatedWallpaperError.installationFailed
            }
            let importedFingerprint = try descriptorFingerprint(at: destination)
            guard importedFingerprint == expectedFingerprint else {
                throw AnimatedWallpaperError.invalidDescriptor
            }

            importCompleted = true
            log(
                "(wallpaper) Eagle bridge imported and verified \(destination.lastPathComponent)"
            )
        }
    }

    private static func sha256(of file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }

    private static func log(_ message: String) {
        Task { @MainActor in
            globallogger.log(message)
        }
    }

    private static func posterBoardContainerID() -> String? {
        EaglePosterBoardUUID.discoverAndSave()
    }

    private struct DescriptorFingerprint: Equatable {
        let files: [DescriptorFileFingerprint]
    }

    private struct DescriptorFileFingerprint: Equatable {
        let relativePath: String
        let byteCount: UInt64
        let sha256: Data
    }
}
