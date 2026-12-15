import Darwin
import Foundation

@main
enum MediaStoreChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("eagle-media-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EagleCustomMediaDiskStore(root: root)
        let thumbnail = Data([0xff, 0xd8, 0xff, 0xd9])
        let first = try store.save(
            data: Data([1, 2, 3]), temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let initialIDs = try store.load().map(\.id)
        let verified = try store.verifiedMediaURL(for: first)
        precondition(initialIDs == [first.id])
        precondition(verified == store.mediaURL(for: first))

        var edit = first.edit
        edit.scale = 2
        edit.offsetX = -0.5
        let updated = try store.updateEdit(id: first.id, edit: edit)
        precondition(updated.first?.edit == edit)
        precondition((try? store.verifiedMediaURL(for: first)) == nil,
                     "A stale edit must not authorize a native read")
        var bad = edit
        bad.scale = .infinity
        precondition((try? store.updateEdit(id: first.id, edit: bad)) == nil)
        let savedEdit = try store.load().first?.edit
        precondition(savedEdit == edit)

        let media = store.mediaURL(for: first)
        try FileManager.default.removeItem(at: media)
        try FileManager.default.createSymbolicLink(at: media, withDestinationURL: root)
        precondition((try? store.load()) == nil, "Symlinked media must be rejected")
        try FileManager.default.removeItem(at: media)
        try Data([1, 2, 3]).write(to: media)

        // A hardlink has no symlink bit, but lets another name mutate the
        // supposed private copy. Reject it without deleting either name.
        let externalMedia = root.appendingPathComponent("external-media.png")
        try Data([1, 2, 3]).write(to: externalMedia)
        try FileManager.default.removeItem(at: media)
        precondition(Darwin.link(externalMedia.path, media.path) == 0)
        precondition((try? store.load()) == nil, "Hardlinked media must be rejected")
        precondition((try? store.verifiedMediaURL(for: first)) == nil)
        try FileManager.default.removeItem(at: media)
        try Data([1, 2, 3]).write(to: media)
        let recoveredMediaCount = try store.load().count
        precondition(recoveredMediaCount == 1)

        let thumbnailPath = store.thumbnailURL(for: first)
        let externalThumbnail = root.appendingPathComponent("external-thumbnail.jpg")
        try thumbnail.write(to: externalThumbnail)
        try FileManager.default.removeItem(at: thumbnailPath)
        precondition(Darwin.link(externalThumbnail.path, thumbnailPath.path) == 0)
        precondition((try? store.load()) == nil, "Hardlinked thumbnail must be rejected")
        try FileManager.default.removeItem(at: thumbnailPath)
        try thumbnail.write(to: thumbnailPath)
        let recoveredThumbnailCount = try store.load().count
        precondition(recoveredThumbnailCount == 1)

        let indexPath = root.appendingPathComponent("Library.json")
        let indexBytes = try Data(contentsOf: indexPath)
        let externalIndex = root.appendingPathComponent("external-index.json")
        try indexBytes.write(to: externalIndex)
        try FileManager.default.removeItem(at: indexPath)
        precondition(Darwin.link(externalIndex.path, indexPath.path) == 0)
        precondition((try? store.load()) == nil, "Hardlinked index must be rejected")
        try FileManager.default.removeItem(at: indexPath)
        try indexBytes.write(to: indexPath)
        let recoveredIndexCount = try store.load().count
        let externalIndexBytes = try Data(contentsOf: externalIndex)
        precondition(recoveredIndexCount == 1 && externalIndexBytes == indexBytes)

        let second = try store.save(
            data: Data([4, 5, 6]), temporaryFile: nil, thumbnail: thumbnail,
            format: .jpeg, pixelWidth: 20, pixelHeight: 20,
            duration: nil, for: .island
        )
        let assets = root.appendingPathComponent("Assets", isDirectory: true)
        let thumbnails = root.appendingPathComponent("Thumbnails", isDirectory: true)

        // A picker-owned movie may grow after its size precheck. The library
        // must stop the copy and leave both the index and earlier assets intact.
        let growing = root.appendingPathComponent("growing.mov")
        precondition(FileManager.default.createFile(atPath: growing.path, contents: Data([1])))
        let growingHandle = try FileHandle(forWritingTo: growing)
        let initialLength = Int(EagleCustomMediaPolicy.maxVideoInputBytes)
        try growingHandle.truncate(atOffset: UInt64(initialLength))
        let growthAttempt = Task.detached { () -> Bool in
            do {
                _ = try store.save(
                    data: nil, temporaryFile: growing, thumbnail: thumbnail,
                    format: .mov, pixelWidth: 20, pixelHeight: 20,
                    duration: 1, for: .dock
                )
                return false
            } catch EagleCustomMediaError.fileTooLarge {
                return true
            } catch {
                return false
            }
        }
        var copying = false
        for _ in 0..<5_000 {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []
            if let name = names.first(where: { $0.hasPrefix(".import-") }),
               let size = try? FileManager.default.attributesOfItem(
                   atPath: assets.appendingPathComponent(name).path
               )[.size] as? Int,
               size >= 1_048_576, size < initialLength / 2 {
                copying = true
                break
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(copying, "Could not observe the store copy in progress")
        try growingHandle.seekToEnd()
        try growingHandle.write(contentsOf: Data([2]))
        try growingHandle.close()
        let rejectedGrowth = await growthAttempt.value
        precondition(rejectedGrowth, "Store accepted a growing movie")
        let preservedIDs = try store.load().map(\.id)
        precondition(preservedIDs == [second.id, first.id])
        let remainingNames = try FileManager.default.contentsOfDirectory(atPath: assets.path)
        precondition(remainingNames.allSatisfy { !$0.hasPrefix(".import-") },
                     "A partial movie remained after rejection")

        // Foundation's non-atomic Data.write can leave a partial file when a
        // write fails. Restrict this process to two bytes and confirm the
        // owned descriptor writer removes its own partial staging output.
        do {
            var originalLimit = rlimit()
            precondition(Darwin.getrlimit(RLIMIT_FSIZE, &originalLimit) == 0)
            let previousSignal = Darwin.signal(SIGXFSZ, SIG_IGN)
            var limited = originalLimit
            limited.rlim_cur = 2
            precondition(Darwin.setrlimit(RLIMIT_FSIZE, &limited) == 0)
            defer {
                _ = Darwin.setrlimit(RLIMIT_FSIZE, &originalLimit)
                _ = Darwin.signal(SIGXFSZ, previousSignal)
            }
            let partial = root.appendingPathComponent("partial-thumbnail.jpg")
            do {
                _ = try EagleBoundedDownloadedData.writeLocalData(
                    Data(repeating: 0xff, count: 4096), to: partial,
                    maximumBytes: 4096
                )
                preconditionFailure("Accepted a truncated data write")
            } catch {
                precondition(!FileManager.default.fileExists(atPath: partial.path),
                             "Failed data write left a partial owned file")
            }
        }

        let oldDate = Date().addingTimeInterval(-2 * 60 * 60)
        let futureNow = Date().addingTimeInterval(3 * 60 * 60)
        let oldSource = root.appendingPathComponent("old-source.mov")
        try Data([8]).write(to: oldSource)
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate, .creationDate: oldDate], ofItemAtPath: oldSource.path
        )
        let freshCopy = assets.appendingPathComponent("\(UUID().uuidString).mov")
        try FileManager.default.copyItem(at: oldSource, to: freshCopy)
        let earlyCleanup = try store.reclaimUnreferencedMedia()
        precondition(earlyCleanup.removed == 0 && FileManager.default.fileExists(atPath: freshCopy.path),
                     "A newly copied, old-dated import was mistaken for a stale orphan")
        try FileManager.default.removeItem(at: freshCopy)
        try FileManager.default.removeItem(at: oldSource)
        let orphanID = UUID().uuidString
        let oldAsset = assets.appendingPathComponent("\(orphanID).png")
        let oldThumbnail = thumbnails.appendingPathComponent("\(orphanID).jpg")
        let oldStaging = assets.appendingPathComponent(".import-\(UUID().uuidString)")
        let recentStaging = assets.appendingPathComponent(".import-\(UUID().uuidString)")
        let unrelated = assets.appendingPathComponent("notes.txt")
        let symlink = assets.appendingPathComponent("\(UUID().uuidString).png")
        for url in [oldAsset, oldThumbnail, oldStaging, recentStaging, unrelated] {
            try Data([9]).write(to: url)
        }
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: root)
        for url in [oldAsset, oldThumbnail, oldStaging] {
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
        }
        try FileManager.default.setAttributes(
            [.modificationDate: futureNow.addingTimeInterval(-30 * 60)],
            ofItemAtPath: recentStaging.path
        )
        let removed = try store.reclaimUnreferencedMedia(now: futureNow)
        precondition(removed.removed == 3 && removed.scanned <= 256,
                     "Only old, owned orphan files should be reclaimed within the scan cap")
        precondition([oldAsset, oldThumbnail, oldStaging].allSatisfy {
            !FileManager.default.fileExists(atPath: $0.path)
        })
        precondition([recentStaging, unrelated, symlink, store.mediaURL(for: first),
                      store.mediaURL(for: second)].allSatisfy {
            FileManager.default.fileExists(atPath: $0.path)
        }, "Live, recent, unrelated and symlinked files must remain")

        let remaining = try store.delete(id: first.id)
        precondition(remaining.assets.map(\.id) == [second.id] && remaining.storageCleanupVerified)
        precondition(!FileManager.default.fileExists(atPath: media.path))

        // Reproduce an index commit followed by a denied unlink. The old
        // implementation returned an empty library without telling callers
        // that the imported bytes were still taking space on disk.
        let deniedRoot = root.appendingPathComponent("delete-denied", isDirectory: true)
        let deniedStore = EagleCustomMediaDiskStore(root: deniedRoot)
        let deniedAsset = try deniedStore.save(
            data: Data([3, 4, 5]), temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let deniedMedia = deniedStore.mediaURL(for: deniedAsset)
        let deniedAssets = deniedMedia.deletingLastPathComponent()
        let deniedResult = try deniedStore.delete(id: deniedAsset.id) {
            precondition(Darwin.chmod(deniedAssets.path, 0o500) == 0)
        }
        precondition(Darwin.chmod(deniedAssets.path, 0o700) == 0)
        let deniedStored = try deniedStore.load()
        precondition(deniedResult.assets.isEmpty && !deniedResult.storageCleanupVerified &&
                     deniedStored.isEmpty &&
                     FileManager.default.fileExists(atPath: deniedMedia.path),
                     "Fixture did not reproduce a committed index with retained bytes")
        let laterCleanup = try deniedStore.reclaimUnreferencedMedia(
            now: Date().addingTimeInterval(2 * 60 * 60)
        )
        precondition(laterCleanup.removed == 1 &&
                     !FileManager.default.fileExists(atPath: deniedMedia.path),
                     "Bounded orphan cleanup did not reclaim the retained owned file")

        // A replacement between committing Library.json and cleaning up the
        // old paths must never let Delete recurse into someone else's data.
        for mediaAsDirectory in [true, false] {
            let deleteRoot = root.appendingPathComponent(
                "delete-replacement-\(mediaAsDirectory)", isDirectory: true
            )
            let deleteStore = EagleCustomMediaDiskStore(root: deleteRoot)
            let saved = try deleteStore.save(
                data: Data([1, 2, 3]), temporaryFile: nil, thumbnail: thumbnail,
                format: .png, pixelWidth: 10, pixelHeight: 10,
                duration: nil, for: .dock
            )
            let mediaName = deleteStore.mediaURL(for: saved)
            let thumbnailName = deleteStore.thumbnailURL(for: saved)
            let foreign = root.appendingPathComponent("foreign-delete-\(mediaAsDirectory)")
            try Data([42]).write(to: foreign)
            let directoryName = mediaAsDirectory ? mediaName : thumbnailName
            let linkedName = mediaAsDirectory ? thumbnailName : mediaName
            let sentinel = directoryName.appendingPathComponent("keep")
            let afterDelete = try deleteStore.delete(id: saved.id) {
                try! FileManager.default.removeItem(at: mediaName)
                try! FileManager.default.removeItem(at: thumbnailName)
                try! FileManager.default.createDirectory(
                    at: directoryName, withIntermediateDirectories: false
                )
                try! Data([43]).write(to: sentinel)
                try! FileManager.default.createSymbolicLink(
                    at: linkedName, withDestinationURL: foreign
                )
            }
            let storedAfterDelete = try deleteStore.load()
            precondition(afterDelete.assets.isEmpty && !afterDelete.storageCleanupVerified &&
                         storedAfterDelete.isEmpty,
                         "A replacement was mislabeled as confirmed storage cleanup")
            let committedIndex = try Data(contentsOf:
                deleteRoot.appendingPathComponent("Library.json"))
            precondition(!String(decoding: committedIndex, as: UTF8.self)
                .contains(saved.id.uuidString),
                "Library.json still contains the deleted selection")
            precondition(FileManager.default.fileExists(atPath: sentinel.path),
                         "Delete recursively removed a replacement directory")
            precondition((try? FileManager.default.destinationOfSymbolicLink(
                atPath: linkedName.path)) != nil,
                "Delete removed a replacement symlink")
            let foreignData = try Data(contentsOf: foreign)
            precondition(foreignData == Data([42]),
                         "Delete modified a replacement symlink target")
        }
        // Renaming the original inode before cleanup leaves its bytes on
        // disk even though the original pathname has a different occupant.
        // An inode mismatch alone must not report freed storage.
        let movedRoot = root.appendingPathComponent("delete-moved-inode", isDirectory: true)
        let movedStore = EagleCustomMediaDiskStore(root: movedRoot)
        let movedAsset = try movedStore.save(
            data: Data([7, 8, 9]), temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let movedMedia = movedStore.mediaURL(for: movedAsset)
        let retainedMedia = movedMedia.deletingLastPathComponent()
            .appendingPathComponent("retained-original.png")
        let movedResult = try movedStore.delete(id: movedAsset.id) {
            try! FileManager.default.moveItem(at: movedMedia, to: retainedMedia)
            try! Data([99]).write(to: movedMedia)
        }
        let retainedBytes = try Data(contentsOf: retainedMedia)
        let replacementBytes = try Data(contentsOf: movedMedia)
        precondition(movedResult.assets.isEmpty && !movedResult.storageCleanupVerified &&
                     retainedBytes == Data([7, 8, 9]) &&
                     replacementBytes == Data([99]),
                     "Moved original bytes were mislabeled as freed or replacement was removed")
        let index = root.appendingPathComponent("Library.json")
        let validIndex = try Data(contentsOf: index)
        let laterOrphan = assets.appendingPathComponent("\(UUID().uuidString).png")
        try Data([8]).write(to: laterOrphan)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: laterOrphan.path)
        try Data("broken".utf8).write(to: index)
        precondition((try? store.reclaimUnreferencedMedia()) == nil &&
                     FileManager.default.fileExists(atPath: laterOrphan.path),
                     "Invalid index must never authorize cleanup")
        try FileManager.default.removeItem(at: index)
        let missingIndexCleanup = try store.reclaimUnreferencedMedia()
        precondition(missingIndexCleanup.removed == 0 && missingIndexCleanup.scanned == 0 &&
                     FileManager.default.fileExists(atPath: laterOrphan.path),
                     "Missing index must never authorize cleanup")
        try validIndex.write(to: index)
        let anotherOrphan = assets.appendingPathComponent("\(UUID().uuidString).gif")
        try Data([7]).write(to: anotherOrphan)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: anotherOrphan.path)
        let oneEntry = try store.reclaimUnreferencedMedia(now: futureNow, maximumScannedEntries: 1)
        precondition(oneEntry.scanned == 1 && oneEntry.removed <= 1,
                     "Cleanup must stop enumeration at its per-pass scan limit")
        for _ in 0..<2 {
            let extra = assets.appendingPathComponent("\(UUID().uuidString).png")
            try Data([6]).write(to: extra)
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: extra.path)
        }
        let firstCleanup = try store.reclaimUnreferencedMedia(now: futureNow, maximumRemovals: 1)
        precondition(firstCleanup.removed == 1 && firstCleanup.scanned <= 256,
                     "Cleanup must honor its per-launch removal cap")
        let secondCleanup = try store.reclaimUnreferencedMedia(now: futureNow, maximumRemovals: 1)
        precondition(secondCleanup.removed == 1 && secondCleanup.scanned <= 256)
        let finalIDs = try store.load().map(\.id)
        precondition(finalIDs == [second.id])

        // Orphan pruning must unlink only a single, still-owned direct file.
        // It must never recurse into an occupied package name or remove a
        // hardlink whose other name is outside the media library.
        let pruningRoot = root.appendingPathComponent("pruning-safety", isDirectory: true)
        let pruningStore = EagleCustomMediaDiskStore(root: pruningRoot)
        let live = try pruningStore.save(
            data: Data([1, 2, 3]), temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let pruningAssets = pruningRoot.appendingPathComponent("Assets", isDirectory: true)
        let foreign = root.appendingPathComponent("foreign.png")
        let linkedOrphan = pruningAssets.appendingPathComponent("\(UUID().uuidString).png")
        try Data([5]).write(to: foreign)
        precondition(Darwin.link(foreign.path, linkedOrphan.path) == 0)
        let occupiedPackage = pruningAssets.appendingPathComponent(".import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: occupiedPackage, withIntermediateDirectories: false)
        let sentinel = occupiedPackage.appendingPathComponent("keep")
        try Data([6]).write(to: sentinel)
        let directOrphan = pruningAssets.appendingPathComponent("\(UUID().uuidString).png")
        try Data([7]).write(to: directOrphan)
        for url in [foreign, occupiedPackage, directOrphan] {
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
        }
        let safePruning = try pruningStore.reclaimUnreferencedMedia(now: futureNow)
        precondition(safePruning.removed == 1 && safePruning.scanned <= 256)
        precondition(!FileManager.default.fileExists(atPath: directOrphan.path))
        precondition([foreign, linkedOrphan, sentinel, pruningStore.mediaURL(for: live)].allSatisfy {
            FileManager.default.fileExists(atPath: $0.path)
        })

        let replacedName = pruningAssets.appendingPathComponent("\(UUID().uuidString).png")
        try Data([8]).write(to: replacedName)
        let ownedName = EagleOwnedFileIdentity(regularFileAt: replacedName)!
        try FileManager.default.removeItem(at: replacedName)
        try FileManager.default.createDirectory(at: replacedName, withIntermediateDirectories: false)
        let replacementSentinel = replacedName.appendingPathComponent("keep")
        try Data([9]).write(to: replacementSentinel)
        precondition(!ownedName.removeIfOwned(at: replacedName))
        precondition(FileManager.default.fileExists(atPath: replacementSentinel.path))
        print("PASS: custom media persistence, stale authorization, symlinks, selective deletion and bounded orphan cleanup")
    }
}
