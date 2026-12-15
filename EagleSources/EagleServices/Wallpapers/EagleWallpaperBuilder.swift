import AVFoundation
import Darwin
import Foundation
import UIKit

/// A draft is owned only while its opened directory is the one Eagle created.
nonisolated struct EagleWallpaperDraftIdentity: Sendable, Equatable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }

    func matches(_ info: stat) -> Bool {
        info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
            info.st_dev == device && info.st_ino == inode
    }
}

/// Removes only completed names from older Eagle builder sessions. A current
/// build or the selected video can remain live while another build starts.
nonisolated enum EagleWallpaperBuildDrafts {
    static let sessionID = UUID()
    private static let maximumRootEntries = 4096
    private static let maximumRemovals = 8
    private static let maximumDraftEntries = 1024
    private static let maximumDepth = 16

    private enum DraftLocation {
        case root, descriptor, versions, versionOne, contents, wallpaper
        case background, floating, backgroundAssets, floatingAssets
    }

    enum Kind {
        case poster
        case still

        var prefix: String { self == .poster ? "EaglePoster-" : "EagleStill-" }
    }

    static func newDirectory(in directory: URL, kind: Kind) -> URL {
        directory.appendingPathComponent(
            "\(kind.prefix)\(sessionID.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
    }

    static func createOwnedDirectory(at directory: URL) throws -> EagleWallpaperDraftIdentity {
        let parent = directory.deletingLastPathComponent()
        let parentFD = parent.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard parentFD >= 0 else { throw posixError() }
        defer { _ = Darwin.close(parentFD) }
        var openedParent = stat()
        var namedParent = stat()
        guard Darwin.fstat(parentFD, &openedParent) == 0,
              Darwin.lstat(parent.path, &namedParent) == 0,
              EagleWallpaperDraftIdentity(openedParent).matches(namedParent) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let name = directory.lastPathComponent
        guard isBuildName(name),
              name.withCString({ Darwin.mkdirat(parentFD, $0, 0o700) }) == 0 else {
            throw posixError()
        }
        let draftFD = name.withCString {
            Darwin.openat(parentFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard draftFD >= 0 else { throw posixError() }
        defer { _ = Darwin.close(draftFD) }
        var opened = stat()
        var named = stat()
        guard Darwin.fstat(draftFD, &opened) == 0,
              name.withCString({ Darwin.fstatat(parentFD, $0, &named, AT_SYMLINK_NOFOLLOW) }) == 0,
              EagleWallpaperDraftIdentity(opened).matches(named),
              Darwin.lstat(parent.path, &namedParent) == 0,
              EagleWallpaperDraftIdentity(openedParent).matches(namedParent) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return EagleWallpaperDraftIdentity(opened)
    }

    @discardableResult
    static func pruneOrphans(
        in directory: URL,
        preserving source: URL? = nil,
        currentSession: UUID = sessionID,
        beforeQuarantine: ((URL) -> Void)? = nil,
        afterQuarantine: ((URL) -> Void)? = nil
    ) -> Int {
        var rootInfo = stat()
        guard lstat(directory.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { return 0 }
        let rootFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return 0 }
        defer { _ = Darwin.close(rootFD) }
        var openedRoot = stat()
        guard Darwin.fstat(rootFD, &openedRoot) == 0,
              EagleWallpaperDraftIdentity(rootInfo).matches(openedRoot) else { return 0 }
        let scanFD = Darwin.dup(rootFD)
        guard scanFD >= 0 else { return 0 }
        guard let stream = Darwin.fdopendir(scanFD) else {
            _ = Darwin.close(scanFD)
            return 0
        }
        defer { Darwin.closedir(stream) }

        let rootPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
        var currentRoot = stat()
        guard Darwin.lstat(directory.path, &currentRoot) == 0,
              EagleWallpaperDraftIdentity(openedRoot).matches(currentRoot) else { return 0 }
        let sourcePath = source?.resolvingSymlinksInPath().standardizedFileURL.path
        var sourceInfo = stat()
        let sourceIdentity: (dev_t, ino_t)? = source.flatMap {
            Darwin.lstat($0.path, &sourceInfo) == 0 ? (sourceInfo.st_dev, sourceInfo.st_ino) : nil
        }
        var removed = 0
        var scanned = 0
        while scanned < maximumRootEntries,
              removed < maximumRemovals,
              let candidate = Darwin.readdir(stream) {
            scanned += 1
            let bytes = withUnsafeBytes(of: candidate.pointee.d_name) { Array($0.prefix { $0 != 0 }) }
            guard let name = String(bytes: bytes, encoding: .utf8),
                  name != ".", name != ".." else { continue }
            let identifier: String
            if name.hasPrefix(Kind.poster.prefix) {
                identifier = String(name.dropFirst(Kind.poster.prefix.count))
            } else if name.hasPrefix(Kind.still.prefix) {
                identifier = String(name.dropFirst(Kind.still.prefix.count))
            } else { continue }
            guard isPreviousBuild(identifier, currentSession: currentSession) else { continue }
            let entry = directory.appendingPathComponent(name, isDirectory: true)
            var entryInfo = stat()
            guard name.withCString({ Darwin.fstatat(rootFD, $0, &entryInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
                  (entryInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { continue }
            let entryPath = rootPath + "/" + name
            if let sourcePath,
               sourcePath == entryPath || sourcePath.hasPrefix(entryPath + "/") { continue }
            beforeQuarantine?(entry)
            if removeDirectory(in: rootFD, named: name,
                               identity: EagleWallpaperDraftIdentity(entryInfo),
                               protectedFile: sourceIdentity,
                               afterQuarantine: afterQuarantine.map { callback in
                                   { quarantined in callback(directory.appendingPathComponent(quarantined)) }
                               }) {
                removed += 1
            }
        }
        return removed
    }

    /// Also used for normal and failed builds. The caller keeps the identity
    /// captured immediately after creating the root; cleanup cannot claim a
    /// later occupant at the same pathname.
    @discardableResult
    static func removeOwnedDirectory(at directory: URL, identity: EagleWallpaperDraftIdentity) -> Bool {
        let name = directory.lastPathComponent
        guard isBuildName(name) else { return false }
        let parent = directory.deletingLastPathComponent()
        var parentInfo = stat()
        guard Darwin.lstat(parent.path, &parentInfo) == 0,
              parentInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
        let rootFD = parent.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return false }
        defer { _ = Darwin.close(rootFD) }
        var openedParent = stat()
        guard Darwin.fstat(rootFD, &openedParent) == 0,
              EagleWallpaperDraftIdentity(parentInfo).matches(openedParent) else { return false }
        return removeDirectory(in: rootFD, named: name, identity: identity)
    }

    private static func removeDirectory(
        in rootFD: Int32, named name: String, identity: EagleWallpaperDraftIdentity,
        protectedFile: (dev_t, ino_t)? = nil,
        afterQuarantine: ((String) -> Void)? = nil
    ) -> Bool {
        var namedInfo = stat()
        guard name.withCString({ Darwin.fstatat(rootFD, $0, &namedInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
              identity.matches(namedInfo) else { return false }
        let quarantine = ".eagle-wallpaper-prune-" + UUID().uuidString
        let renamed = name.withCString { original in
            quarantine.withCString { privateName in
                Darwin.renameatx_np(rootFD, original, rootFD, privateName, UInt32(RENAME_EXCL))
            }
        }
        guard renamed == 0 else { return false }
        var completed = false
        defer {
            if !completed {
                // EXCL never replaces a new occupant. A failed restore leaves
                // the quarantined item intact for a later manual inspection.
                var remaining = stat()
                if quarantine.withCString({ Darwin.fstatat(rootFD, $0, &remaining, AT_SYMLINK_NOFOLLOW) }) == 0,
                   identity.matches(remaining) {
                    _ = quarantine.withCString { privateName in
                        name.withCString { original in
                            Darwin.renameatx_np(rootFD, privateName, rootFD, original, UInt32(RENAME_EXCL))
                        }
                    }
                }
            }
        }
        afterQuarantine?(quarantine)
        guard quarantine.withCString({ Darwin.fstatat(rootFD, $0, &namedInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
              identity.matches(namedInfo) else { return false }
        let draftFD = quarantine.withCString {
            Darwin.openat(rootFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard draftFD >= 0 else { return false }
        defer { _ = Darwin.close(draftFD) }
        var openedDraft = stat()
        guard Darwin.fstat(draftFD, &openedDraft) == 0,
              identity.matches(openedDraft) else { return false }
        var remaining = maximumDraftEntries
        guard removeContents(in: draftFD, location: .root, depth: 0, remaining: &remaining,
                             protectedFile: protectedFile),
              quarantine.withCString({ Darwin.fstatat(rootFD, $0, &namedInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
              identity.matches(namedInfo),
              quarantine.withCString({ Darwin.unlinkat(rootFD, $0, AT_REMOVEDIR) }) == 0 else {
            return false
        }
        completed = true
        return true
    }

    private static func removeContents(
        in directoryFD: Int32, location: DraftLocation, depth: Int, remaining: inout Int,
        protectedFile: (dev_t, ino_t)?
    ) -> Bool {
        guard depth < maximumDepth,
              let entries = names(in: directoryFD, maximum: remaining) else { return false }
        remaining -= entries.count
        // Reject an unrelated tree before deleting any child at this level.
        if location == .root && entries.count > 1 { return false }
        var inspected: [(name: String, info: stat)] = []
        for name in entries {
            var info = stat()
            guard name.withCString({ Darwin.fstatat(directoryFD, $0, &info, AT_SYMLINK_NOFOLLOW) }) == 0 else {
                return false
            }
            let kind = info.st_mode & mode_t(S_IFMT)
            if kind == mode_t(S_IFDIR) {
                guard childLocation(of: name, in: location) != nil else { return false }
            } else {
                guard kind == mode_t(S_IFREG), info.st_nlink == 1,
                      ownsFile(name, in: location) else { return false }
            }
            inspected.append((name, info))
        }
        for (name, inspectedInfo) in inspected {
            var before = stat()
            guard name.withCString({ Darwin.fstatat(directoryFD, $0, &before, AT_SYMLINK_NOFOLLOW) }) == 0 else {
                return false
            }
            guard sameEntry(inspectedInfo, before) else { return false }
            let kind = before.st_mode & mode_t(S_IFMT)
            let child = kind == mode_t(S_IFDIR) ? childLocation(of: name, in: location) : nil
            guard child != nil ||
                    (kind == mode_t(S_IFREG) && before.st_nlink == 1 &&
                     ownsFile(name, in: location)) else { return false }
            if let protectedFile,
               before.st_dev == protectedFile.0 && before.st_ino == protectedFile.1 { return false }
            let privateName = ".eagle-wallpaper-child-" + UUID().uuidString
            let renamed = name.withCString { original in
                privateName.withCString { quarantine in
                    Darwin.renameatx_np(directoryFD, original, directoryFD, quarantine, UInt32(RENAME_EXCL))
                }
            }
            guard renamed == 0 else { return false }
            var removed = false
            defer {
                if !removed {
                    var remainingChild = stat()
                    if privateName.withCString({ Darwin.fstatat(directoryFD, $0, &remainingChild, AT_SYMLINK_NOFOLLOW) }) == 0,
                       sameEntry(before, remainingChild) {
                        _ = privateName.withCString { quarantine in
                            name.withCString { original in
                                Darwin.renameatx_np(directoryFD, quarantine, directoryFD, original, UInt32(RENAME_EXCL))
                            }
                        }
                    }
                }
            }
            var current = stat()
            guard privateName.withCString({ Darwin.fstatat(directoryFD, $0, &current, AT_SYMLINK_NOFOLLOW) }) == 0,
                  sameEntry(before, current) else { return false }
            if kind == mode_t(S_IFDIR) {
                let childFD = privateName.withCString {
                    Darwin.openat(directoryFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                guard childFD >= 0 else { return false }
                var opened = stat()
                let valid = Darwin.fstat(childFD, &opened) == 0 && sameEntry(before, opened)
                let cleaned = valid && removeContents(in: childFD, location: child!, depth: depth + 1,
                                                       remaining: &remaining,
                                                       protectedFile: protectedFile)
                _ = Darwin.close(childFD)
                guard cleaned,
                      privateName.withCString({ Darwin.fstatat(directoryFD, $0, &current, AT_SYMLINK_NOFOLLOW) }) == 0,
                      sameEntry(before, current),
                      privateName.withCString({ Darwin.unlinkat(directoryFD, $0, AT_REMOVEDIR) }) == 0 else {
                    return false
                }
            } else {
                guard privateName.withCString({ Darwin.unlinkat(directoryFD, $0, 0) }) == 0 else {
                    return false
                }
            }
            removed = true
        }
        return true
    }

    private static func sameEntry(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino &&
            (left.st_mode & mode_t(S_IFMT)) == (right.st_mode & mode_t(S_IFMT))
    }

    private static func childLocation(of name: String, in parent: DraftLocation) -> DraftLocation? {
        switch parent {
        case .root:
            return UUID(uuidString: name)?.uuidString == name ? .descriptor : nil
        case .descriptor: return name == "versions" ? .versions : nil
        case .versions: return name == "1" ? .versionOne : nil
        case .versionOne: return name == "contents" ? .contents : nil
        case .contents:
            return ["9183.Custom-810w-1080h@2x~ipad.wallpaper",
                    "9183.Eagle-810w-1080h@2x~ipad.wallpaper"].contains(name) ? .wallpaper : nil
        case .wallpaper:
            if ["9183.Custom_Background-810w-1080h@2x~ipad.ca",
                "9183.Eagle_Background-810w-1080h@2x~ipad.ca"].contains(name) { return .background }
            if ["9183.Custom_Floating-810w-1080h@2x~ipad.ca",
                "9183.Eagle_Floating-810w-1080h@2x~ipad.ca"].contains(name) { return .floating }
            return nil
        case .background: return name == "assets" ? .backgroundAssets : nil
        case .floating: return name == "assets" ? .floatingAssets : nil
        case .backgroundAssets, .floatingAssets: return nil
        }
    }

    private static func ownsFile(_ name: String, in location: DraftLocation) -> Bool {
        switch location {
        case .descriptor:
            return ["com.apple.posterkit.provider.descriptor.identifier",
                    "com.apple.posterkit.role.identifier", "providerInfo.plist"].contains(name)
        case .contents:
            return name == "com.apple.posterkit.provider.contents.userInfo"
        case .wallpaper:
            return name == "Wallpaper.plist"
        case .background, .floating:
            return name == "main.caml" || name == "index.xml"
        case .backgroundAssets:
            guard name.hasSuffix(".jpg"),
                  let index = Int(name.dropLast(4)) else { return false }
            return index >= 0 && index < 300 && String(index) + ".jpg" == name
        case .floatingAssets:
            return name == "subject.png"
        case .root, .versions, .versionOne: return false
        }
    }

    private static func posixError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    private static func names(in directoryFD: Int32, maximum: Int) -> [String]? {
        guard maximum > 0 else { return nil }
        let scanFD = Darwin.dup(directoryFD)
        guard scanFD >= 0 else { return nil }
        guard let stream = Darwin.fdopendir(scanFD) else {
            _ = Darwin.close(scanFD)
            return nil
        }
        defer { Darwin.closedir(stream) }
        Darwin.rewinddir(stream)
        var entries: [String] = []
        while true {
            errno = 0
            guard let entry = Darwin.readdir(stream) else { return errno == 0 ? entries : nil }
            let bytes = withUnsafeBytes(of: entry.pointee.d_name) { Array($0.prefix { $0 != 0 }) }
            guard let name = String(bytes: bytes, encoding: .utf8) else { return nil }
            if name == "." || name == ".." { continue }
            guard entries.count < maximum else { return nil }
            entries.append(name)
        }
    }

    private static func isBuildName(_ name: String) -> Bool {
        let identifier: String
        if name.hasPrefix(Kind.poster.prefix) {
            identifier = String(name.dropFirst(Kind.poster.prefix.count))
        } else if name.hasPrefix(Kind.still.prefix) {
            identifier = String(name.dropFirst(Kind.still.prefix.count))
        } else { return false }
        if UUID(uuidString: identifier) != nil { return true }
        let parts = identifier.split(separator: "-")
        return parts.count == 10 &&
            UUID(uuidString: parts.prefix(5).joined(separator: "-")) != nil &&
            UUID(uuidString: parts.suffix(5).joined(separator: "-")) != nil
    }

    private static func isPreviousBuild(_ identifier: String, currentSession: UUID) -> Bool {
        // Earlier versions used EaglePoster-<UUID> and EagleStill-<UUID>.
        if UUID(uuidString: identifier) != nil { return true }
        let parts = identifier.split(separator: "-")
        guard parts.count == 10,
              let session = UUID(uuidString: parts.prefix(5).joined(separator: "-")),
              UUID(uuidString: parts.suffix(5).joined(separator: "-")) != nil else { return false }
        return session != currentSession
    }
}

nonisolated enum AnimatedWallpaperBuilder {
    static let maximumDuration = 12.0
    static let maximumFrames = 300

    struct BuildResult: Sendable {
        let workingRoot: URL
        let descriptorURL: URL
        let identity: EagleWallpaperDraftIdentity

        @discardableResult
        func cleanup() -> Bool {
            EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)
        }
    }

    @MainActor static func recommendedPixelSize() -> CGSize {
        let native = UIScreen.main.nativeBounds.size
        let shortEdge = min(native.width, native.height)
        let longEdge = max(native.width, native.height)
        let targetShort = min(shortEdge, 1080)
        let scale = targetShort / shortEdge
        return CGSize(width: targetShort, height: floor(longEdge * scale))
    }

    static func build(
        video: URL,
        autoReverses: Bool,
        targetSize: CGSize,
        isCancelled: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> BuildResult {
        let fm = FileManager.default
        EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory, preserving: video)
        let workingRoot = EagleWallpaperBuildDrafts.newDirectory(in: fm.temporaryDirectory, kind: .poster)
        let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let identity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: workingRoot)

        do {
            try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: false)
            let identifier = Int.random(in: 10_000...99_999)
            let wallpaperName = "9183.Custom-810w-1080h@2x~ipad.wallpaper"
            let contents = descriptorURL.appendingPathComponent("versions/1/contents", isDirectory: true)
            let wallpaper = contents.appendingPathComponent(wallpaperName, isDirectory: true)
            let backgroundName = "9183.Custom_Background-810w-1080h@2x~ipad.ca"
            let floatingName = "9183.Custom_Floating-810w-1080h@2x~ipad.ca"
            let background = wallpaper.appendingPathComponent(backgroundName, isDirectory: true)
            let floating = wallpaper.appendingPathComponent(floatingName, isDirectory: true)
            let assets = background.appendingPathComponent("assets", isDirectory: true)
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            try fm.createDirectory(at: floating, withIntermediateDirectories: true)

            try Data("\(identifier)".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier"))
            try Data("PRPosterRoleLockScreen".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.role.identifier"))
            guard let providerInfo = Data(base64Encoded: providerInfoBase64) else {
                throw AnimatedWallpaperError.installationFailed
            }
            try providerInfo.write(to: descriptorURL.appendingPathComponent("providerInfo.plist"))

            let userInfo: [String: Any] = [
                "posterEnvironmentOverrides": Data("{}".utf8),
                "wallpaperRepresentingFileName": wallpaperName,
                "wallpaperRepresentingIdentifier": identifier
            ]
            try plistData(userInfo).write(to: contents.appendingPathComponent("com.apple.posterkit.provider.contents.userInfo"))

            let wallpaperPlist: [String: Any] = [
                "appearanceAware": true,
                "assets": [
                    "lockAndHome": [
                        "default": [
                            "backgroundAnimationFileName": backgroundName,
                            "floatingAnimationFileNameKey": floatingName,
                            "identifier": identifier,
                            "name": "Lavender",
                            "type": "LayeredAnimation"
                        ]
                    ]
                ],
                "contentVersion": 2.01,
                "family": "Marble",
                "identifier": identifier,
                "logicalScreenClass": "810w-1080h@2x~ipad",
                "name": "Lavender",
                "preferredProminentColor": ["dark": "#000000", "default": "#FFFFFF"],
                "version": 1
            ]
            try plistData(wallpaperPlist).write(to: wallpaper.appendingPathComponent("Wallpaper.plist"))

            let width = max(1, Int(targetSize.width.rounded()))
            let height = max(1, Int(targetSize.height.rounded()))
            try emptyFloatingCAML(width: width, height: height).data(using: .utf8)!.write(to: floating.appendingPathComponent("main.caml"))
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: floating.appendingPathComponent("index.xml"))

            progress(0.03, EagleLocalization.text(en: "Reading video", es: "Leyendo el video"))
            let asset = AVURLAsset(url: video)
            let durationTime = try await asset.load(.duration)
            let duration = CMTimeGetSeconds(durationTime)
            guard duration.isFinite, duration > 0 else { throw AnimatedWallpaperError.invalidVideo }
            guard duration <= maximumDuration else { throw AnimatedWallpaperError.videoTooLong }
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw AnimatedWallpaperError.invalidVideo
            }

            let nominalFrameRate = try await track.load(.nominalFrameRate)
            let sourceFPS = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30
            let requestedFPS = min(30, max(15, sourceFPS))
            let frameCount = min(maximumFrames, max(2, Int(floor(duration * requestedFPS))))
            let effectiveFPS = Double(frameCount) / duration
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: targetSize.width * 1.15, height: targetSize.height * 1.15)

            var frameValues = ""
            for index in 0..<frameCount {
                if isCancelled() { throw AnimatedWallpaperError.cancelled }
                try autoreleasepool {
                    let seconds = min(duration - 0.001, Double(index) / effectiveFPS)
                    let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
                    let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
                    guard let data = jpegAspectFill(cgImage, size: targetSize) else {
                        throw AnimatedWallpaperError.noFrames
                    }
                    try data.write(to: assets.appendingPathComponent("\(index).jpg"))
                    frameValues += "\t\t\t<CGImage src=\"assets/\(index).jpg\"/>\n"
                }
                progress(
                    Double(index + 1) / Double(frameCount),
                    EagleLocalization.text(
                        en: "Processing frame \(index + 1) of \(frameCount)",
                        es: "Procesando cuadro \(index + 1) de \(frameCount)"
                    )
                )
            }

            guard !frameValues.isEmpty else { throw AnimatedWallpaperError.noFrames }
            let animationDuration = Double(frameCount) / effectiveFPS
            let main = animatedCAML(
                width: width,
                height: height,
                duration: animationDuration,
                autoReverses: autoReverses,
                values: frameValues
            )
            try main.data(using: .utf8)!.write(to: background.appendingPathComponent("main.caml"))
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: background.appendingPathComponent("index.xml"))

            return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL, identity: identity)
        } catch {
            _ = EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)
            throw error
        }
    }

    static func build(
        stillImage: UIImage,
        floatingImage: UIImage? = nil,
        name: String,
        targetSize: CGSize
    ) throws -> BuildResult {
        let fm = FileManager.default
        EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory)
        let workingRoot = EagleWallpaperBuildDrafts.newDirectory(in: fm.temporaryDirectory, kind: .still)
        let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let identity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: workingRoot)

        do {
            try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: false)
            let identifier = Int.random(in: 100_000...999_999)
            let wallpaperName = "9183.Eagle-810w-1080h@2x~ipad.wallpaper"
            let contents = descriptorURL.appendingPathComponent("versions/1/contents", isDirectory: true)
            let wallpaper = contents.appendingPathComponent(wallpaperName, isDirectory: true)
            let backgroundName = "9183.Eagle_Background-810w-1080h@2x~ipad.ca"
            let floatingName = "9183.Eagle_Floating-810w-1080h@2x~ipad.ca"
            let background = wallpaper.appendingPathComponent(backgroundName, isDirectory: true)
            let floating = wallpaper.appendingPathComponent(floatingName, isDirectory: true)
            let assets = background.appendingPathComponent("assets", isDirectory: true)
            let floatingAssets = floating.appendingPathComponent("assets", isDirectory: true)
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            try fm.createDirectory(at: floating, withIntermediateDirectories: true)

            try Data("\(identifier)".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier"))
            try Data("PRPosterRoleLockScreen".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.role.identifier"))
            guard let providerInfo = Data(base64Encoded: providerInfoBase64) else {
                throw AnimatedWallpaperError.installationFailed
            }
            try providerInfo.write(to: descriptorURL.appendingPathComponent("providerInfo.plist"))

            let userInfo: [String: Any] = [
                "posterEnvironmentOverrides": Data("{}".utf8),
                "wallpaperRepresentingFileName": wallpaperName,
                "wallpaperRepresentingIdentifier": identifier
            ]
            try plistData(userInfo).write(to: contents.appendingPathComponent("com.apple.posterkit.provider.contents.userInfo"))

            let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Eagle Composer" : name
            let wallpaperPlist: [String: Any] = [
                "appearanceAware": true,
                "assets": [
                    "lockAndHome": [
                        "default": [
                            "backgroundAnimationFileName": backgroundName,
                            "floatingAnimationFileNameKey": floatingName,
                            "identifier": identifier,
                            "name": displayName,
                            "type": "LayeredAnimation"
                        ]
                    ]
                ],
                "contentVersion": 2.01,
                "family": "Eagle",
                "identifier": identifier,
                "logicalScreenClass": "810w-1080h@2x~ipad",
                "name": displayName,
                "preferredProminentColor": ["dark": "#000000", "default": "#FFFFFF"],
                "version": 1
            ]
            try plistData(wallpaperPlist).write(to: wallpaper.appendingPathComponent("Wallpaper.plist"))

            let width = max(1, Int(targetSize.width.rounded()))
            let height = max(1, Int(targetSize.height.rounded()))
            if let floatingImage,
               let subject = pngAspectFill(floatingImage, size: targetSize) {
                try fm.createDirectory(at: floatingAssets, withIntermediateDirectories: true)
                try subject.write(to: floatingAssets.appendingPathComponent("subject.png"))
                try depthFloatingCAML(width: width, height: height)
                    .data(using: .utf8)!
                    .write(to: floating.appendingPathComponent("main.caml"))
            } else {
                try emptyFloatingCAML(width: width, height: height)
                    .data(using: .utf8)!
                    .write(to: floating.appendingPathComponent("main.caml"))
            }
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: floating.appendingPathComponent("index.xml"))

            guard let cgImage = stillImage.cgImage,
                  let frame = jpegAspectFill(cgImage, size: targetSize) else {
                throw AnimatedWallpaperError.noFrames
            }
            try frame.write(to: assets.appendingPathComponent("0.jpg"))
            try frame.write(to: assets.appendingPathComponent("1.jpg"))
            let values = "\t\t\t<CGImage src=\"assets/0.jpg\"/>\n\t\t\t<CGImage src=\"assets/1.jpg\"/>\n"
            let main = animatedCAML(
                width: width,
                height: height,
                duration: 8,
                autoReverses: false,
                values: values
            )
            try main.data(using: .utf8)!.write(to: background.appendingPathComponent("main.caml"))
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: background.appendingPathComponent("index.xml"))

            return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL, identity: identity)
        } catch {
            _ = EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)
            throw error
        }
    }

    private static func plistData(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }

    private static func jpegAspectFill(_ image: CGImage, size: CGSize) -> Data? {
        // targetSize is already in pixels. Avoid multiplying JPEG frame
        // dimensions by the display scale (and the corresponding memory cost).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rendered = renderer.image { _ in
            let source = UIImage(cgImage: image)
            let sourceSize = source.size
            let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)
            let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
            source.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return rendered.jpegData(compressionQuality: 0.72)
    }

    private static func pngAspectFill(_ image: UIImage, size: CGSize) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let sourceSize = image.size
            guard sourceSize.width > 0, sourceSize.height > 0 else { return }
            let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)
            let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let origin = CGPoint(
                x: (size.width - drawSize.width) / 2,
                y: (size.height - drawSize.height) / 2
            )
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return rendered.pngData()
    }

    private static func indexXML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>assetManifest</key><string>assetManifest.caml</string>
            <key>documentHeight</key><real>\(height)</real>
            <key>documentResizesToView</key><true/>
            <key>documentWidth</key><real>\(width)</real>
            <key>dynamicGuidesEnabled</key><true/>
            <key>geometryFlipped</key><false/>
            <key>guidesEnabled</key><true/>
            <key>interactiveMouseEventsEnabled</key><true/>
            <key>interactiveShowsCursor</key><true/>
            <key>interactiveTouchEventsEnabled</key><false/>
            <key>loopEnd</key><real>0.0</real>
            <key>loopStart</key><real>0.0</real>
            <key>loopingEnabled</key><false/>
            <key>multitouchDisablesMouse</key><false/>
            <key>multitouchEnabled</key><false/>
            <key>presentationMouseEventsEnabled</key><true/>
            <key>presentationShowsCursor</key><true/>
            <key>presentationTouchEventsEnabled</key><false/>
            <key>rootDocument</key><string>main.caml</string>
            <key>savesWindowFrame</key><false/>
            <key>scalesToFitInPlayer</key><true/>
            <key>showsTouches</key><true/>
            <key>snappingEnabled</key><true/>
            <key>timelineMarkers</key><string>[(null)]</string>
            <key>touchesColor</key><string>1 1 0 0.8</string>
            <key>unitsInPixelsInPlayer</key><true/>
        </dict>
        </plist>
        """
    }

    private static func emptyFloatingCAML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_BACKGROUND" position="\(width / 2) \(height / 2)">
            <sublayers>
              <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" anchorPoint="0 0" bounds="0 0 0 0" contentsFormat="RGBA8" cornerCurve="circular" name="_CENTER_BACKGROUND" position="\(width / 2) \(height / 2)"/>
            </sublayers>
            \(stateMarkup)
          </CALayer>
        </caml>
        """
    }

    private static func depthFloatingCAML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
            <sublayers>
              <CATransformLayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Depth" position="\(width / 2) \(height / 2)">
                <sublayers>
                  <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Subject" position="\(width / 2) \(height / 2)">
                    <contents type="CGImage" src="assets/subject.png"/>
                  </CALayer>
                </sublayers>
              </CATransformLayer>
            </sublayers>
            \(stateMarkup)
          </CALayer>
        </caml>
        """
    }

    private static func animatedCAML(width: Int, height: Int, duration: Double, autoReverses: Bool, values: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
            <sublayers>
              <CATransformLayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" allowsHitTesting="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Motion" position="\(width / 2) \(height / 2)">
                <sublayers>
                  <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Video" position="\(width / 2) \(height / 2)">
                    <contents type="CGImage" src="assets/0.jpg"/>
                    <animations>
                      <animation type="CAKeyframeAnimation" calculationMode="linear" keyPath="contents" beginTime="1e-100" duration="\(duration)" removedOnCompletion="0" repeatCount="inf" repeatDuration="0" speed="1" timeOffset="0" autoreverses="\(autoReverses ? 1 : 0)">
                        <values>
        \(values)                        </values>
                      </animation>
                    </animations>
                  </CALayer>
                </sublayers>
              </CATransformLayer>
            </sublayers>
            \(stateMarkup)
          </CALayer>
        </caml>
        """
    }

    private static let stateMarkup = """
    <states>
      <LKState name="Locked"><elements/></LKState>
      <LKState name="Unlock"><elements/></LKState>
      <LKState name="Sleep"><elements/></LKState>
    </states>
    <stateTransitions>
      <LKStateTransition fromState="*" toState="Unlock"><elements/></LKStateTransition>
      <LKStateTransition fromState="Unlock" toState="*"><elements/></LKStateTransition>
      <LKStateTransition fromState="*" toState="Locked"><elements/></LKStateTransition>
      <LKStateTransition fromState="Locked" toState="*"><elements/></LKStateTransition>
      <LKStateTransition fromState="*" toState="Sleep"><elements/></LKStateTransition>
      <LKStateTransition fromState="Sleep" toState="*"><elements/></LKStateTransition>
    </stateTransitions>
    """

    private static let providerInfoBase64 = "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGmCwwVFhogVSRudWxs0w0ODxASFFdOUy5rZXlzWk5TLm9iamVjdHNWJGNsYXNzoRGAAqETgAOABV8QHGtDb25maWd1cmF0aW9uTGFzdFVzZURhdGVLZXnSFw8YGVdOUy50aW1lI0HGwARI1HUUgATSGxwdHlokY2xhc3NuYW1lWCRjbGFzc2VzVk5TRGF0ZaIdH1hOU09iamVjdNIbHCEiXxATTlNNdXRhYmxlRGljdGlvbmFyeaMjJB9fEBNOU011dGFibGVEaWN0aW9uYXJ5XE5TRGljdGlvbmFyeQAIABEAGgAkACkAMgA3AEkATABRAFMAWgBgAGcAbwB6AIEAgwCFAIcAiQCLAKoArwC3AMAAwgDHANIA2wDiAOUA7gDzAQkBDQEjAAAAAAAAAgEAAAAAAAAAJQAAAAAAAAAAAAAAAAAAATA="
}
