import Foundation

@main struct DescriptorSafetyChecks {
    static func main() throws {
        let fm = FileManager.default
        let fixtureBase = URL(fileURLWithPath: "/private/var/tmp/eagle-descriptor-safety-fixtures", isDirectory: true)
        let fixture = fixtureBase
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fixture) }
        let validMetadata = fixture.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
        let validMetadataBytes = try PropertyListSerialization.data(
            fromPropertyList: ["MCMMetadataIdentifier": "com.apple.PosterBoard"],
            format: .xml, options: 0
        )
        try validMetadataBytes.write(to: validMetadata)
        let foreignContainer = fixtureBase.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: foreignContainer, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: foreignContainer) }
        let foreignMetadata = foreignContainer.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
        let foreignMetadataBytes = try PropertyListSerialization.data(
            fromPropertyList: ["MCMMetadataIdentifier": "com.example.OtherApp"],
            format: .xml, options: 0
        )
        try foreignMetadataBytes.write(to: foreignMetadata)

        func root(_ name: String) -> URL {
            fixture.appendingPathComponent(
                "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/test/descriptors/" + name,
                isDirectory: true
            )
        }
        func requireBlocked(_ action: () throws -> Void) {
            do {
                try action()
                preconditionFailure("unsafe descriptor action was accepted")
            } catch EagleGuardianError.unsafeSnapshot {
                return
            } catch {
                preconditionFailure("unexpected descriptor error: \(error)")
            }
        }

        let validRoot = root("valid")
        try fm.createDirectory(at: validRoot.appendingPathComponent("nested"), withIntermediateDirectories: true)
        let original = validRoot.appendingPathComponent("nested/original.txt")
        try Data("ORIGINAL".utf8).write(to: original)
        let snapshot = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [validRoot.path])
        precondition(snapshot.count == 1 && snapshot[0].data == Data("ORIGINAL".utf8))
        let historicalAlias = String(validRoot.path.dropFirst("/private".count))
        let aliasSnapshot = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [historicalAlias])
        precondition(aliasSnapshot.count == 1 && aliasSnapshot[0].data == snapshot[0].data)
        try Data("CHANGED".utf8).write(to: original)
        let extra = validRoot.appendingPathComponent("extra.txt")
        try Data("EXTRA".utf8).write(to: extra)
        let restored = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [validRoot.path], files: snapshot
        )
        precondition(restored == 1)
        let restoredBytes = try Data(contentsOf: original)
        precondition(restoredBytes == Data("ORIGINAL".utf8))
        precondition(!fm.fileExists(atPath: extra.path))

        let largeRoot = root("bounded-read")
        try fm.createDirectory(at: largeRoot, withIntermediateDirectories: true)
        let largeURL = largeRoot.appendingPathComponent("twenty-megabytes.bin")
        let largeBytes = Data(repeating: 0x6a, count: 20 * 1024 * 1024)
        try largeBytes.write(to: largeURL)
        let largeSnapshot = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [largeRoot.path])
        precondition(largeSnapshot.count == 1 && largeSnapshot[0].data == largeBytes)
        try Data("changed".utf8).write(to: largeURL)
        let largeRestored = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [largeRoot.path], files: largeSnapshot
        )
        precondition(largeRestored == 1)
        let largeReadback = try Data(contentsOf: largeURL)
        precondition(largeReadback == largeBytes)

        let regularSwap = largeRoot.appendingPathComponent("regular-swap.bin")
        try Data("OLD".utf8).write(to: regularSwap)
        let observedSize = try regularSwap.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        try fm.removeItem(at: regularSwap)
        try Data("NEW SIZE".utf8).write(to: regularSwap)
        requireBlocked { _ = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: regularSwap.path, expectedBytes: observedSize,
            maximumBytes: 64 * 1024 * 1024, mapped: true
        ) }

        let sameSizeSwap = largeRoot.appendingPathComponent("same-size-before-observation.bin")
        try Data("OLD".utf8).write(to: sameSizeSwap)
        let sameSizeObserved = try sameSizeSwap.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        try fm.removeItem(at: sameSizeSwap)
        try Data("NEW".utf8).write(to: sameSizeSwap)
        let boundedReplacement = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: sameSizeSwap.path, expectedBytes: sameSizeObserved,
            maximumBytes: 64 * 1024 * 1024, mapped: true
        )
        precondition(boundedReplacement == Data("NEW".utf8))

        let inodeRace = largeRoot.appendingPathComponent("same-size-after-observation.bin")
        try Data("BASE".utf8).write(to: inodeRace)
        var swappedAfterObservation = false
        DescriptorReadHook.callback = { path in
            guard path == inodeRace.path else { return }
            do {
                try fm.removeItem(at: inodeRace)
                try Data("NEXT".utf8).write(to: inodeRace)
                swappedAfterObservation = true
            } catch {
                preconditionFailure("could not replace observed inode: \(error)")
            }
        }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: inodeRace.path, expectedBytes: 4,
            maximumBytes: 64 * 1024 * 1024, mapped: true
        ) }
        precondition(swappedAfterObservation)

        let linkRace = largeRoot.appendingPathComponent("link-after-observation.bin")
        try Data("LINK".utf8).write(to: linkRace)
        var linkedAfterObservation = false
        DescriptorReadHook.callback = { path in
            guard path == linkRace.path else { return }
            do {
                try fm.removeItem(at: linkRace)
                try fm.createSymbolicLink(at: linkRace, withDestinationURL: largeURL)
                linkedAfterObservation = true
            } catch {
                preconditionFailure("could not link observed inode: \(error)")
            }
        }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: linkRace.path, expectedBytes: 4,
            maximumBytes: 64 * 1024 * 1024, mapped: true
        ) }
        precondition(linkedAfterObservation)

        let linkedSwap = largeRoot.appendingPathComponent("linked-swap.bin")
        try Data("OLD".utf8).write(to: linkedSwap)
        let linkedObservedSize = try linkedSwap.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        try fm.removeItem(at: linkedSwap)
        try fm.createSymbolicLink(at: linkedSwap, withDestinationURL: largeURL)
        requireBlocked { _ = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: linkedSwap.path, expectedBytes: linkedObservedSize,
            maximumBytes: 64 * 1024 * 1024, mapped: true
        ) }

        let oversizedSparse = largeRoot.appendingPathComponent("oversized-sparse.bin")
        try Data().write(to: oversizedSparse)
        let sparseHandle = try FileHandle(forWritingTo: oversizedSparse)
        try sparseHandle.truncate(atOffset: 64 * 1024 * 1024 + 1)
        try sparseHandle.close()
        requireBlocked { _ = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: oversizedSparse.path, expectedBytes: 1,
            maximumBytes: 64 * 1024 * 1024, mapped: true
        ) }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.readDescriptorFile(
            at: oversizedSparse.path, expectedBytes: 1,
            maximumBytes: 1, mapped: false
        ) }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [largeRoot.path]) }

        let foreignRoot = foreignContainer.appendingPathComponent(
            "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/test/descriptors/foreign",
            isDirectory: true
        )
        try fm.createDirectory(at: foreignRoot, withIntermediateDirectories: true)
        let foreignSentinel = foreignRoot.appendingPathComponent("sentinel.txt")
        try Data("KEEP FOREIGN".utf8).write(to: foreignSentinel)
        let foreignFile = CompleteStyleFileSnapshot(
            path: foreignRoot.appendingPathComponent("replacement.txt").path,
            data: Data("REPLACED FOREIGN".utf8)
        )
        requireBlocked { _ = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [foreignRoot.path]) }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [foreignRoot.path], files: [foreignFile]
        ) }
        let foreignRemoval = CompleteWallpaperStyleEngine.removeTrackedDescriptors(paths: [foreignRoot.path])
        precondition(foreignRemoval.removed == 0 && foreignRemoval.unresolvedPaths == [foreignRoot.path])
        let foreignSentinelBytes = try Data(contentsOf: foreignSentinel)
        precondition(foreignSentinelBytes == Data("KEEP FOREIGN".utf8))

        let outside = fixture.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        let parent = fixture.appendingPathComponent(
            "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/linked",
            isDirectory: true
        )
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: parent.appendingPathComponent("descriptors", isDirectory: true),
            withDestinationURL: outside
        )
        let linkedRoot = parent.appendingPathComponent("descriptors/theme", isDirectory: true)
        try fm.createDirectory(at: linkedRoot, withIntermediateDirectories: true)
        let sentinel = outside.appendingPathComponent("theme/sentinel.txt")
        try Data("KEEP".utf8).write(to: sentinel)
        let incoming = CompleteStyleFileSnapshot(
            path: linkedRoot.appendingPathComponent("replacement.txt").path,
            data: Data("REPLACED".utf8)
        )
        requireBlocked { _ = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [linkedRoot.path]) }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [linkedRoot.path], files: [incoming]
        ) }
        let linkedRemoval = CompleteWallpaperStyleEngine.removeTrackedDescriptors(paths: [linkedRoot.path])
        precondition(linkedRemoval.removed == 0 && linkedRemoval.unresolvedPaths == [linkedRoot.path])
        let sentinelBytes = try Data(contentsOf: sentinel)
        precondition(sentinelBytes == Data("KEEP".utf8))

        let childRoot = root("child-link")
        try fm.createDirectory(at: childRoot, withIntermediateDirectories: true)
        let childSentinel = childRoot.appendingPathComponent("sentinel.txt")
        try Data("KEEP CHILD".utf8).write(to: childSentinel)
        try fm.createSymbolicLink(
            at: childRoot.appendingPathComponent("sub", isDirectory: true),
            withDestinationURL: outside
        )
        let linkedFile = CompleteStyleFileSnapshot(
            path: childRoot.appendingPathComponent("sub/foreign.txt").path,
            data: Data("FOREIGN".utf8)
        )
        requireBlocked { _ = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [childRoot.path]) }
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [childRoot.path], files: [linkedFile]
        ) }
        let safeFile = CompleteStyleFileSnapshot(
            path: childRoot.appendingPathComponent("safe.txt").path,
            data: Data("SAFE".utf8)
        )
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [childRoot.path], files: [safeFile]
        ) }
        let firstRoot = root("first-before-unsafe")
        try fm.createDirectory(at: firstRoot, withIntermediateDirectories: true)
        let firstSentinel = firstRoot.appendingPathComponent("sentinel.txt")
        try Data("KEEP FIRST".utf8).write(to: firstSentinel)
        let firstFile = CompleteStyleFileSnapshot(
            path: firstRoot.appendingPathComponent("replacement.txt").path,
            data: Data("REPLACED FIRST".utf8)
        )
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [firstRoot.path, childRoot.path], files: [firstFile]
        ) }
        let firstSentinelBytes = try Data(contentsOf: firstSentinel)
        precondition(firstSentinelBytes == Data("KEEP FIRST".utf8))
        let childRemoval = CompleteWallpaperStyleEngine.removeTrackedDescriptors(paths: [childRoot.path])
        precondition(childRemoval.removed == 0 && childRemoval.unresolvedPaths == [childRoot.path])
        let childSentinelBytes = try Data(contentsOf: childSentinel)
        precondition(childSentinelBytes == Data("KEEP CHILD".utf8))

        let manipulatedRoot = root("manipulated")
        try fm.createDirectory(at: manipulatedRoot, withIntermediateDirectories: true)
        let manipulatedSentinel = manipulatedRoot.appendingPathComponent("sentinel.txt")
        try Data("KEEP MANIPULATED".utf8).write(to: manipulatedSentinel)
        let traversal = CompleteStyleFileSnapshot(
            path: manipulatedRoot.path + "/../neighbor.txt", data: Data("BAD".utf8)
        )
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [manipulatedRoot.path], files: [traversal]
        ) }
        let manipulatedSentinelBytes = try Data(contentsOf: manipulatedSentinel)
        precondition(manipulatedSentinelBytes == Data("KEEP MANIPULATED".utf8))

        let conflictRoot = root("conflicting-files")
        try fm.createDirectory(at: conflictRoot, withIntermediateDirectories: true)
        let conflictSentinel = conflictRoot.appendingPathComponent("sentinel.txt")
        try Data("KEEP CONFLICT".utf8).write(to: conflictSentinel)
        let conflictFiles = [
            CompleteStyleFileSnapshot(
                path: conflictRoot.appendingPathComponent("entry").path, data: Data("FILE".utf8)
            ),
            CompleteStyleFileSnapshot(
                path: conflictRoot.appendingPathComponent("entry/child").path, data: Data("CHILD".utf8)
            )
        ]
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [conflictRoot.path], files: conflictFiles
        ) }
        let conflictSentinelBytes = try Data(contentsOf: conflictSentinel)
        precondition(conflictSentinelBytes == Data("KEEP CONFLICT".utf8))
        requireBlocked { _ = try CompleteWallpaperStyleEngine.snapshotDescriptors(paths: [root("missing").path]) }

        try foreignMetadataBytes.write(to: validMetadata)
        requireBlocked { _ = try CompleteWallpaperStyleEngine.restoreDescriptors(
            directories: [validRoot.path], files: snapshot
        ) }
        let noAccessRemoval = CompleteWallpaperStyleEngine.removeTrackedDescriptors(paths: [validRoot.path])
        precondition(noAccessRemoval.removed == 0 && noAccessRemoval.unresolvedPaths == [validRoot.path])
        let retainedOriginal = try Data(contentsOf: original)
        precondition(retainedOriginal == Data("ORIGINAL".utf8))

        print("PASS: legitimate, /var alias and 20 MiB descriptor snapshot/restore; oversized sparse, size-changed and post-observation inode/link reads blocked; same-size pre-observation replacement remains bounded; foreign container, missing metadata, symlinks, multiple roots, manipulated and conflicting paths blocked before deletion")
    }
}
