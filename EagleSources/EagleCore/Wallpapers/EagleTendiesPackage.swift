// Package validation and descriptor preparation stay independent of the PosterBoard access engine.
import Foundation

nonisolated enum EagleTendiesPackageError: Error {
    case invalidPackage
    case packageTooLarge
    case noDescriptors
    case tooManyDescriptors
    case unsupportedExtension
}

nonisolated enum EagleTendiesProvider {
    static let collections = "com.apple.WallpaperKit.CollectionsPoster"
    static let mercury = "com.apple.MercuryPoster"
    static let photos = "com.apple.PhotosUIPrivate.PhotosPosterProvider"
}

nonisolated struct EagleTendiesDescriptor: Sendable {
    let url: URL
    let extensionIdentifier: String
}

nonisolated enum EagleTendiesPackage {
    static let maximumCompressedSize = 120 * 1024 * 1024
    private static let maximumExpandedSize: UInt64 = 1_200 * 1024 * 1024
    private static let maximumArchiveEntries = 4096
    private static let maximumDescriptors = 64
    private static let maximumMetadataPlistBytes = 32 * 1024 * 1024
    private static let maximumMetadataUpdatesBytes = 128 * 1024 * 1024

    static func withDescriptors<Result>(
        data: Data,
        maximumDescriptorsPerInstall: Int,
        log: @escaping @Sendable (String) -> Void,
        _ body: ([EagleTendiesDescriptor]) throws -> Result
    ) throws -> Result {
        guard data.count <= maximumCompressedSize else {
            throw EagleTendiesPackageError.packageTooLarge
        }

        // Bound central-directory parsing and temporary-file creation before
        // the descriptor limit can be checked. Reject entry-count bombs early.
        let archive = try ZipArchive(
            data: data, log: log, maximumEntries: maximumArchiveEntries
        )
        let expandedSize = archive.entries.reduce(UInt64(0)) { partial, entry in
            partial.addingReportingOverflow(entry.uncompressedSize).overflow
                ? UInt64.max
                : partial + entry.uncompressedSize
        }
        guard expandedSize <= maximumExpandedSize else {
            throw EagleTendiesPackageError.packageTooLarge
        }
        // A metadata plist is decoded into a dictionary during identity
        // randomization. Reject an oversized declared entry before writing
        // its expanded bytes into the temporary package.
        guard !archive.entries.contains(where: { entry in
            let name = entry.path.replacingOccurrences(of: "\\", with: "/")
                .split(separator: "/").last
            return (name == "Wallpaper.plist" ||
                    name == "com.apple.posterkit.provider.contents.userInfo") &&
                entry.uncompressedSize > UInt64(maximumMetadataPlistBytes)
        }) else {
            throw EagleTendiesPackageError.packageTooLarge
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("EagleTendies-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try extract(archive, to: root, log: log)
        let descriptors = try findDescriptors(in: root)
        log("(wallpaper) found \(descriptors.count) installable descriptor(s)")
        guard !descriptors.isEmpty else { throw EagleTendiesPackageError.noDescriptors }
        guard descriptors.count <= maximumDescriptors else {
            throw EagleTendiesPackageError.tooManyDescriptors
        }
        // Each class-7 comparison is deliberately one wallpaper at a time.
        guard descriptors.count <= maximumDescriptorsPerInstall else {
            throw EagleTendiesPackageError.tooManyDescriptors
        }
        return try body(descriptors)
    }

    private static func extract(_ archive: ZipArchive, to root: URL, log: (String) -> Void) throws {
        let rootFD = root.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { _ = Darwin.close(rootFD) }
        var extractedFiles = 0

        for entry in archive.entries {
            let normalized = entry.path.replacingOccurrences(of: "\\", with: "/")
            let archiveComponents = normalized.split(separator: "/", omittingEmptySubsequences: true)
            if archiveComponents.contains(where: { $0.caseInsensitiveCompare("__MACOSX") == .orderedSame }) ||
                archiveComponents.last?.hasPrefix("._") == true ||
                archiveComponents.last == ".DS_Store" {
                continue
            }

            // Build the destination one validated relative component at a time.
            // A second string-prefix check used to reject every valid entry on
            // device because iOS represented the temporary container through
            // different /var and /private/var aliases.
            let components = archiveComponents.filter { $0 != "." }
            guard !components.isEmpty,
                  !normalized.hasPrefix("/"),
                  !normalized.contains("\0"),
                  !components.contains("..") else {
                log("(wallpaper) ignored unsafe archive entry: \(entry.path)")
                continue
            }

            var output = root
            for component in components {
                output.appendPathComponent(String(component), isDirectory: false)
            }

            if entry.isDirectory {
                let directory = try openContainedDirectory(root: rootFD, components: components)
                _ = Darwin.close(directory)
            } else {
                let parent = try openContainedDirectory(
                    root: rootFD, components: Array(components.dropLast())
                )
                defer { _ = Darwin.close(parent) }
                try archive.extract(entry, to: output, parentFD: parent)
                extractedFiles += 1
            }
        }

        log("(wallpaper) extracted \(extractedFiles) files into the temporary package")
    }

    private static func openContainedDirectory(root: Int32, components: [Substring]) throws -> Int32 {
        var current = Darwin.dup(root)
        guard current >= 0 else { throw CocoaError(.fileWriteUnknown) }
        do {
            for component in components {
                var next = component.withCString {
                    Darwin.openat(current, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                if next < 0, errno == ENOENT {
                    let created = component.withCString {
                        Darwin.mkdirat(current, $0, mode_t(0o777))
                    }
                    guard created == 0 || errno == EEXIST else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    next = component.withCString {
                        Darwin.openat(current, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    }
                }
                guard next >= 0 else { throw CocoaError(.fileWriteUnknown) }
                _ = Darwin.close(current)
                current = next
            }
            return current
        } catch {
            _ = Darwin.close(current)
            throw error
        }
    }

    private static func findDescriptors(in root: URL) throws -> [EagleTendiesDescriptor] {
        let markerName = "com.apple.posterkit.provider.descriptor.identifier"
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw EagleTendiesPackageError.invalidPackage
        }

        var descriptors: [EagleTendiesDescriptor] = []
        for case let file as URL in enumerator {
            let descriptor: URL
            if file.lastPathComponent == markerName {
                descriptor = file.deletingLastPathComponent()
            } else if file.lastPathComponent.caseInsensitiveCompare("versions") == .orderedSame,
                      (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                // Older community packages do not always include the descriptor
                // identifier marker. Nugget recognizes them from the descriptor
                // directory and its versions folder, so Eagle recognizes the same layout.
                let candidate = file.deletingLastPathComponent()
                guard candidate.deletingLastPathComponent().lastPathComponent
                    .lowercased().contains("descriptor") else { continue }
                descriptor = candidate
            } else {
                continue
            }

            let versions = descriptor.appendingPathComponent("versions", isDirectory: true)
            var versionsIsDirectory: ObjCBool = false
            guard fm.fileExists(atPath: versions.path, isDirectory: &versionsIsDirectory),
                  versionsIsDirectory.boolValue else { continue }

            let relativeComponents = descriptor.pathComponents.dropFirst(root.pathComponents.count)
            let extensionIdentifier = try posterExtension(for: Array(relativeComponents))

            if !descriptors.contains(where: { $0.url == descriptor }) {
                descriptors.append(EagleTendiesDescriptor(
                    url: descriptor,
                    extensionIdentifier: extensionIdentifier
                ))
            }
        }
        return descriptors
    }

    private static func posterExtension(for pathComponents: [String]) throws -> String {
        if let extensionsIndex = pathComponents.firstIndex(where: { $0.caseInsensitiveCompare("Extensions") == .orderedSame }),
           pathComponents.indices.contains(extensionsIndex + 1) {
            let identifier = pathComponents[extensionsIndex + 1]
            guard [
                EagleTendiesProvider.collections,
                EagleTendiesProvider.mercury,
                EagleTendiesProvider.photos
            ].contains(identifier) else {
                throw EagleTendiesPackageError.unsupportedExtension
            }
            return identifier
        }

        let descriptorFolder = pathComponents
            .dropLast()
            .last(where: { $0.lowercased().contains("descriptor") })?
            .lowercased() ?? "descriptors"
        if descriptorFolder.contains("mercury") {
            return EagleTendiesProvider.mercury
        }
        if descriptorFolder.contains("video") || descriptorFolder.contains("photos") {
            return EagleTendiesProvider.photos
        }
        return EagleTendiesProvider.collections
    }

    static func randomize(descriptor: URL, log: (String) -> Void) throws {
        let identifier = Int.random(in: 10_000...99_999)
        let fm = FileManager.default

        guard let enumerator = fm.enumerator(
            at: descriptor,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var plistUpdates: [(url: URL, data: Data)] = []
        var metadataBytes = 0
        for case let file as URL in enumerator {
            do {
                let data: Data
                switch file.lastPathComponent {
                case "com.apple.posterkit.provider.contents.userInfo":
                    data = try updatedPlistData(at: file) { plist in
                        _ = replaceValue(
                            forKey: "wallpaperRepresentingIdentifier",
                            with: identifier,
                            in: &plist
                        )
                    }
                case "Wallpaper.plist":
                    data = try updatedPlistData(at: file) { plist in
                        plist["identifier"] = identifier
                    }
                default:
                    continue
                }
                let (next, overflow) = metadataBytes.addingReportingOverflow(data.count)
                guard !overflow, next <= maximumMetadataUpdatesBytes else {
                    throw EagleTendiesPackageError.packageTooLarge
                }
                metadataBytes = next
                plistUpdates.append((file, data))
            } catch EagleTendiesPackageError.packageTooLarge {
                throw EagleTendiesPackageError.packageTooLarge
            } catch {
                // Pocket Poster tolerates opaque legacy metadata one file at a
                // time, but still assigns the descriptor a fresh top-level
                // identity. Aborting here leaves PosterBoard seeing a duplicate
                // and the newly imported wallpaper can remain invisible.
                log(
                    "(wallpaper) skipped legacy identity field in \(file.lastPathComponent): \(error.localizedDescription)"
                )
                continue
            }
        }

        for update in plistUpdates {
            try update.data.write(to: update.url, options: .atomic)
        }
        try Data("\(identifier)".utf8).write(
            to: descriptor.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier"),
            options: .atomic
        )
    }

    private static func updatedPlistData(
        at url: URL,
        mutate: (inout [String: Any]) -> Void
    ) throws -> Data {
        let data: Data
        do {
            data = try EagleBoundedDownloadedData.read(
                at: url, maximumBytes: maximumMetadataPlistBytes
            )
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw EagleTendiesPackageError.packageTooLarge
        }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: &format
        ) as? [String: Any] else {
            throw EagleTendiesPackageError.invalidPackage
        }
        mutate(&plist)
        let updated = try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: format == .openStep ? .xml : format,
            options: 0
        )
        guard updated.count <= maximumMetadataPlistBytes else {
            throw EagleTendiesPackageError.packageTooLarge
        }
        return updated
    }

    @discardableResult
    private static func replaceValue(
        forKey key: String,
        with value: Any,
        in dictionary: inout [String: Any]
    ) -> Bool {
        var replaced = false
        for currentKey in Array(dictionary.keys) {
            if currentKey == key {
                dictionary[currentKey] = value
                replaced = true
            } else if var nested = dictionary[currentKey] as? [String: Any],
                      replaceValue(forKey: key, with: value, in: &nested) {
                dictionary[currentKey] = nested
                replaced = true
            }
        }
        return replaced
    }

}
