import Foundation
import Darwin

/// App-container persistence for imported media. The index is published only
/// after the media and thumbnail are complete. A failed import leaves the
/// previous index and every previous asset intact.
nonisolated struct EagleCustomMediaDiskStore: Sendable {
    struct DeleteResult: Sendable {
        let assets: [EagleCustomMediaAsset]
        let storageCleanupVerified: Bool
    }
    // Index publication and file cleanup are ordered, but are not one durable
    // power-loss transaction. Serialize every in-process read, write and
    // orphan reclamation against this logical catalog.
    private static let operationLock = NSRecursiveLock()
    private static let maximumIndexBytes = 256 * 1024
    let root: URL

    init(root: URL = EagleCustomMediaPolicy.defaultRoot) {
        self.root = root
    }

    private var assetsDirectory: URL { root.appendingPathComponent("Assets", isDirectory: true) }
    private var thumbnailsDirectory: URL { root.appendingPathComponent("Thumbnails", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("Library.json") }

    private struct Index: Codable {
        let version: Int
        let assets: [EagleCustomMediaAsset]
    }

    func mediaURL(for asset: EagleCustomMediaAsset) -> URL {
        assetsDirectory.appendingPathComponent(asset.id.uuidString)
            .appendingPathExtension(asset.format.fileExtension)
    }

    func thumbnailURL(for asset: EagleCustomMediaAsset) -> URL {
        thumbnailsDirectory.appendingPathComponent(asset.id.uuidString)
            .appendingPathExtension("jpg")
    }

    func verifiedMediaURL(for asset: EagleCustomMediaAsset) throws -> URL {
        guard let stored = try load().first(where: { $0.id == asset.id }),
              stored == asset else {
            throw EagleCustomMediaError.assetMissing
        }
        return mediaURL(for: stored)
    }

    func load() throws -> [EagleCustomMediaAsset] {
        Self.operationLock.lock()
        defer { Self.operationLock.unlock() }
        let fm = FileManager.default
        try ensureDirectories(fm)
        guard let data = try readIndexIfPresent() else {
            // No index is a new library only when both owned directories are
            // empty. A missing index beside saved bytes may be a lost commit
            // or an external removal; starting a new catalog would orphan
            // those bytes and allow later reclamation to remove them.
            for directory in [assetsDirectory, thumbnailsDirectory] {
                guard try fm.contentsOfDirectory(atPath: directory.path).isEmpty else {
                    throw EagleCustomMediaError.libraryUnavailable
                }
            }
            return []
        }
        guard let index = try? JSONDecoder().decode(Index.self, from: data),
              index.version == 1,
              index.assets.count <= EagleCustomMediaPolicy.maxAssetsPerSurface * EagleCustomMediaSurface.allCases.count else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        var ids = Set<UUID>()
        for asset in index.assets {
            guard ids.insert(asset.id).inserted,
                  valid(asset),
                  try regularFileSizeIfPresent(mediaURL(for: asset)) == asset.byteCount,
                  let thumbnailSize = try regularFileSizeIfPresent(thumbnailURL(for: asset)),
                  thumbnailSize <= EagleCustomMediaPolicy.maxThumbnailBytes else {
                throw EagleCustomMediaError.libraryUnavailable
            }
        }
        for surface in EagleCustomMediaSurface.allCases {
            let subset = index.assets.filter { $0.surface == surface }
            guard subset.count <= EagleCustomMediaPolicy.maxAssetsPerSurface,
                  subset.reduce(Int64(0), { $0 + $1.byteCount }) <= EagleCustomMediaPolicy.maxBytesPerSurface else {
                throw EagleCustomMediaError.libraryUnavailable
            }
        }
        return index.assets
    }

    /// A crash after moving imported bytes but before committing Library.json,
    /// or a failed best-effort unlink after Delete, can leave files outside the
    /// per-surface quota. Reclaim only old, unreferenced files with Eagle's own
    /// exact naming scheme after the existing index has loaded completely.
    /// The age gate keeps an in-flight import safe if another reader scans.
    func reclaimUnreferencedMedia(
        now: Date = Date(), minimumAge: TimeInterval = 60 * 60,
        maximumScannedEntries: Int = 256, maximumRemovals: Int = 32
    ) throws -> (removed: Int, scanned: Int) {
        Self.operationLock.lock()
        defer { Self.operationLock.unlock() }
        guard minimumAge >= 0, maximumScannedEntries > 0, maximumRemovals > 0,
              try regularFileSizeIfPresent(indexURL) != nil else {
            return (0, 0)
        }
        let current = try load()
        let mediaNames = Set(current.map { mediaURL(for: $0).lastPathComponent })
        let thumbnailNames = Set(current.map { thumbnailURL(for: $0).lastPathComponent })
        let deadline = now.addingTimeInterval(-minimumAge)
        let fm = FileManager.default
        var removed = 0
        var scanned = 0
        for (directory, liveNames, thumbnail) in [
            (assetsDirectory, mediaNames, false),
            (thumbnailsDirectory, thumbnailNames, true)
        ] {
            guard let entries = fm.enumerator(
                at: directory, includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants]
            ) else { throw EagleCustomMediaError.libraryUnavailable }
            while scanned < maximumScannedEntries,
                  removed < maximumRemovals,
                  let url = entries.nextObject() as? URL {
                scanned += 1
                guard url.deletingLastPathComponent().standardizedFileURL ==
                        directory.standardizedFileURL else { continue }
                let name = url.lastPathComponent
                let isStaging = !thumbnail && Self.isOwnedStagingName(name)
                guard isStaging || Self.isOwnedAssetName(name, thumbnail: thumbnail),
                      !liveNames.contains(name) else { continue }
                var info = stat()
                let metadata = url.path.withCString { Darwin.lstat($0, &info) }
                guard metadata == 0,
                      info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                      info.st_nlink == 1 else { continue }
                // FileManager.copyItem preserves a source's old modification
                // date. The inode change time stays recent for a new copy,
                // so an in-flight import must pass both age checks.
                let modified = TimeInterval(info.st_mtimespec.tv_sec) +
                    TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
                let changed = TimeInterval(info.st_ctimespec.tv_sec) +
                    TimeInterval(info.st_ctimespec.tv_nsec) / 1_000_000_000
                guard max(modified, changed) <= deadline.timeIntervalSince1970 else { continue }
                // Never use recursive FileManager removal for a name that an
                // external writer could replace after the age/identity check.
                // unlink() cannot traverse a substituted directory.
                if EagleOwnedFileIdentity(info).removeIfOwned(at: url) {
                    removed += 1
                }
            }
            if scanned >= maximumScannedEntries || removed >= maximumRemovals { break }
        }
        return (removed, scanned)
    }

    private static func isOwnedStagingName(_ name: String) -> Bool {
        let prefix = ".import-"
        guard name.hasPrefix(prefix) else { return false }
        let raw = String(name.dropFirst(prefix.count))
        return UUID(uuidString: raw)?.uuidString == raw
    }

    private static func isOwnedAssetName(_ name: String, thumbnail: Bool) -> Bool {
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        guard (thumbnail && ext == "jpg") ||
              (!thumbnail && ["jpg", "png", "gif", "mov", "mp4", "m4v"].contains(ext)) else {
            return false
        }
        let raw = url.deletingPathExtension().lastPathComponent
        return UUID(uuidString: raw)?.uuidString == raw
    }

    func save(
        data: Data?, temporaryFile: URL?, thumbnail: Data,
        format: EagleCustomMediaFormat, pixelWidth: Int, pixelHeight: Int,
        duration: Double?, for surface: EagleCustomMediaSurface
    ) throws -> EagleCustomMediaAsset {
        Self.operationLock.lock()
        defer { Self.operationLock.unlock() }
        try Task.checkCancellation()
        let fm = FileManager.default
        try ensureDirectories(fm)
        let old = try load()
        let byteCount: Int64
        if let data, temporaryFile == nil {
            byteCount = Int64(data.count)
        } else if let temporaryFile, data == nil {
            byteCount = try regularFileSize(temporaryFile)
        } else {
            throw EagleCustomMediaError.unsupportedFormat
        }
        guard byteCount > 0, byteCount <= maxBytes(for: format),
              thumbnail.count > 3, thumbnail.starts(with: [0xFF, 0xD8]),
              thumbnail.suffix(2).elementsEqual([0xFF, 0xD9]),
              thumbnail.count <= EagleCustomMediaPolicy.maxThumbnailBytes,
              EagleCustomMediaPolicy.validDimensions(
                width: pixelWidth, height: pixelHeight, source: false
              ), validDuration(duration, format: format) else {
            throw EagleCustomMediaError.unsupportedFormat
        }
        let existing = old.filter { $0.surface == surface }
        guard existing.count < EagleCustomMediaPolicy.maxAssetsPerSurface,
              existing.reduce(Int64(0), { $0 + $1.byteCount }) <=
                EagleCustomMediaPolicy.maxBytesPerSurface - byteCount else {
            throw EagleCustomMediaError.libraryFull
        }

        // Establish an empty durable catalog before the first asset is moved.
        // If the app stops before committing that asset, the next launch can
        // still load a valid empty catalog and safely retry. A pre-existing
        // missing catalog with saved bytes was rejected by load() above.
        if try readIndexIfPresent() == nil {
            try persist([])
        }

        let asset = EagleCustomMediaAsset(
            id: UUID(), surface: surface, format: format,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            byteCount: byteCount, duration: duration,
            createdAt: Date(), edit: .init()
        )
        let destination = mediaURL(for: asset)
        let thumbnailDestination = thumbnailURL(for: asset)
        let staging = assetsDirectory.appendingPathComponent(".import-\(asset.id.uuidString)")
        var stagedIdentity: EagleOwnedFileIdentity?
        var publishedIdentity: EagleOwnedFileIdentity?
        var thumbnailIdentity: EagleOwnedFileIdentity?
        defer { stagedIdentity?.removeIfOwned(at: staging) }
        do {
            if let data {
                stagedIdentity = try EagleBoundedDownloadedData.writeLocalData(
                    data, to: staging, maximumBytes: Int(maxBytes(for: format))
                )
            } else if let temporaryFile {
                do {
                    stagedIdentity = try EagleBoundedDownloadedData.copyLocalFile(
                        temporaryFile, to: staging,
                        maximumBytes: Int(maxBytes(for: format))
                    )
                } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
                    throw EagleCustomMediaError.fileTooLarge
                }
            }
            guard let stagedIdentity,
                  EagleOwnedFileIdentity(regularFileAt: staging) == stagedIdentity,
                  try regularFileSize(staging) == byteCount else {
                throw EagleCustomMediaError.libraryUnavailable
            }
            try Task.checkCancellation()
            try fm.moveItem(at: staging, to: destination)
            publishedIdentity = stagedIdentity
            thumbnailIdentity = try EagleBoundedDownloadedData.writeLocalData(
                thumbnail, to: thumbnailDestination,
                maximumBytes: Int(EagleCustomMediaPolicy.maxThumbnailBytes)
            )
            guard let thumbnailIdentity,
                  EagleOwnedFileIdentity(regularFileAt: thumbnailDestination) == thumbnailIdentity,
                  EagleOwnedFileIdentity(regularFileAt: destination) == publishedIdentity,
                  try regularFileSize(thumbnailDestination) == Int64(thumbnail.count) else {
                throw EagleCustomMediaError.libraryUnavailable
            }
            try Task.checkCancellation()
            try persist([asset] + old)
            return asset
        } catch {
            publishedIdentity?.removeIfOwned(at: destination)
            thumbnailIdentity?.removeIfOwned(at: thumbnailDestination)
            throw error
        }
    }

    func updateEdit(id: UUID, edit: EagleCustomMediaEdit) throws -> [EagleCustomMediaAsset] {
        Self.operationLock.lock()
        defer { Self.operationLock.unlock() }
        guard edit.isValid else { throw EagleCustomMediaError.invalidEdit }
        var assets = try load()
        guard let index = assets.firstIndex(where: { $0.id == id }) else {
            throw EagleCustomMediaError.assetMissing
        }
        assets[index].edit = edit
        try persist(assets)
        return assets
    }

    func delete(
        id: UUID, afterIndexCommit: () -> Void = {}
    ) throws -> DeleteResult {
        Self.operationLock.lock()
        defer { Self.operationLock.unlock() }
        let assets = try load()
        guard let asset = assets.first(where: { $0.id == id }) else {
            throw EagleCustomMediaError.assetMissing
        }
        let remaining = assets.filter { $0.id != id }
        let media = mediaURL(for: asset)
        let thumbnail = thumbnailURL(for: asset)
        // A name can change after load() and before cleanup. Capture only
        // direct regular files, then never recursively remove a replacement.
        let mediaIdentity = EagleOwnedFileIdentity(regularFileAt: media)
        let thumbnailIdentity = EagleOwnedFileIdentity(regularFileAt: thumbnail)
        // Commit removal before unlinking bytes. A process interruption may
        // leave an orphan; this ordering alone is not a power-loss journal.
        try persist(remaining)
        afterIndexCommit()
        let removedMedia = mediaIdentity?.removeIfOwned(at: media) == true
        let removedThumbnail = thumbnailIdentity?.removeIfOwned(at: thumbnail) == true
        let mediaNoLongerAtPath = oldFileNoLongerAtPath(media, identity: mediaIdentity)
        let thumbnailNoLongerAtPath = oldFileNoLongerAtPath(thumbnail, identity: thumbnailIdentity)
        return DeleteResult(
            assets: remaining,
            storageCleanupVerified: removedMedia && removedThumbnail &&
                mediaNoLongerAtPath && thumbnailNoLongerAtPath
        )
    }

    private func oldFileNoLongerAtPath(
        _ url: URL, identity: EagleOwnedFileIdentity?
    ) -> Bool {
        // A missing identity after load() means an external replacement raced
        // the commit. A different inode at this pathname also cannot prove
        // that the old file was freed; the caller requires a successful unlink.
        guard let identity else { return false }
        var current = stat()
        guard Darwin.lstat(url.path, &current) == 0 else {
            return errno == ENOENT
        }
        // The old inode may remain when unlink was denied. A different
        // occupant here is not evidence that the old bytes were removed.
        return EagleOwnedFileIdentity(current) != identity
    }

    private func persist(_ assets: [EagleCustomMediaAsset]) throws {
        let data = try JSONEncoder().encode(Index(version: 1, assets: assets))
        guard data.count <= Self.maximumIndexBytes else { throw EagleCustomMediaError.libraryFull }
        try data.write(to: indexURL, options: .atomic)
    }

    private func valid(_ asset: EagleCustomMediaAsset) -> Bool {
        let duration = validDuration(asset.duration, format: asset.format)
        return asset.byteCount > 0 && asset.byteCount <= maxBytes(for: asset.format) &&
            EagleCustomMediaPolicy.validDimensions(width: asset.pixelWidth, height: asset.pixelHeight, source: false) &&
            duration && asset.edit.isValid
    }

    private func validDuration(_ value: Double?, format: EagleCustomMediaFormat) -> Bool {
        if format.kind == .photo { return value == nil }
        guard let value else { return false }
        return value.isFinite && value > 0 && value <= EagleCustomMediaPolicy.maxDuration
    }

    private func maxBytes(for format: EagleCustomMediaFormat) -> Int64 {
        switch format.kind {
        case .photo: EagleCustomMediaPolicy.maxPhotoInputBytes
        case .gif: EagleCustomMediaPolicy.maxGIFInputBytes
        case .video: EagleCustomMediaPolicy.maxVideoInputBytes
        }
    }

    private func ensureDirectories(_ fm: FileManager) throws {
        for directory in [root, assetsDirectory, thumbnailsDirectory] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw EagleCustomMediaError.libraryUnavailable
            }
        }
    }

    private func regularFileSize(_ url: URL) throws -> Int64 {
        guard let size = try regularFileSizeIfPresent(url) else {
            throw EagleCustomMediaError.assetMissing
        }
        return size
    }

    private func regularFileSizeIfPresent(_ url: URL) throws -> Int64? {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw EagleCustomMediaError.libraryUnavailable
        }
        defer { _ = Darwin.close(descriptor) }
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1, info.st_size > 0 else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        return Int64(info.st_size)
    }

    private func readIndexIfPresent() throws -> Data? {
        let descriptor = indexURL.path.withCString {
            Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw EagleCustomMediaError.libraryUnavailable
        }
        defer { _ = Darwin.close(descriptor) }
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_nlink == 1,
              before.st_size > 0, before.st_size <= Self.maximumIndexBytes else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        do {
            let data = try EagleBoundedDownloadedData.read(
                descriptor: descriptor, maximumBytes: Self.maximumIndexBytes
            )
            var after = stat()
            guard data.count == before.st_size,
                  Darwin.fstat(descriptor, &after) == 0,
                  after.st_dev == before.st_dev,
                  after.st_ino == before.st_ino,
                  after.st_nlink == 1, after.st_size == before.st_size else {
                throw EagleCustomMediaError.libraryUnavailable
            }
            return data
        } catch {
            throw EagleCustomMediaError.libraryUnavailable
        }
    }
}
