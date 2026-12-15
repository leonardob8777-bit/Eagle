import Foundation

// This gate exercises the production library and store. Import is stubbed
// because PhotosPicker cannot supply an item in a macOS command-line process.
struct PhotosPickerItem {}

nonisolated struct EagleCustomMediaPrepared: Sendable {
    let data: Data?
    let temporaryFile: TemporaryFile?
    let thumbnail: Data
    let format: EagleCustomMediaFormat
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: Double?

    nonisolated struct TemporaryFile: Sendable { let url: URL }
}

enum EagleCustomMediaImport {
    static func load(_ item: PhotosPickerItem) async throws -> EagleCustomMediaPrepared {
        EagleCustomMediaPrepared(
            data: Data([5, 6, 7, 8]), temporaryFile: nil,
            thumbnail: Data([0xff, 0xd8, 0xff, 0xd9]), format: .png,
            pixelWidth: 10, pixelHeight: 10, duration: nil
        )
    }
}

@main
@MainActor
enum MediaLibraryRecoveryChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("eagle-media-library-recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EagleCustomMediaDiskStore(root: root)
        let originalMedia = Data([1, 2, 3, 4])
        let thumbnail = Data([0xff, 0xd8, 0xff, 0xd9])
        let asset = try store.save(
            data: originalMedia, temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let indexURL = root.appendingPathComponent("Library.json")
        let validIndex = try Data(contentsOf: indexURL)
        try Data("{incomplete".utf8).write(to: indexURL, options: .atomic)
        let damagedIndex = try Data(contentsOf: indexURL)

        let library = EagleCustomMediaLibrary(store: store)
        precondition(library.items.isEmpty && library.loadError != nil,
                     "Unreadable index must be visible as a library error")
        do {
            try library.reload()
            preconditionFailure("Retry accepted the unreadable index")
        } catch EagleCustomMediaError.libraryUnavailable {
            precondition(library.loadError != nil && library.items.isEmpty)
        }
        let retriedIndex = try Data(contentsOf: indexURL)
        let savedMedia = try Data(contentsOf: store.mediaURL(for: asset))
        let savedThumbnail = try Data(contentsOf: store.thumbnailURL(for: asset))
        precondition(retriedIndex == damagedIndex,
                     "Retry must not reset the index")
        precondition(savedMedia == originalMedia,
                     "Retry must not remove the saved media")
        precondition(savedThumbnail == thumbnail,
                     "Retry must not remove the thumbnail")

        try validIndex.write(to: indexURL, options: .atomic)
        try library.reload()
        precondition(library.loadError == nil && library.items.map(\.id) == [asset.id],
                     "A repaired index must restore the same saved selection")

        // A healthy library can become unreadable while the editor is open.
        // Every mutating entry point must then surface the library failure,
        // retain the original bytes and allow recovery after repair.
        for operation in 0..<3 {
            try Data("{later-corruption".utf8).write(to: indexURL, options: .atomic)
            do {
                switch operation {
                case 0: _ = try await library.importItem(PhotosPickerItem(), for: .dock)
                case 1: try library.updateEdit(id: asset.id, edit: .init())
                default: try library.delete(asset)
                }
                preconditionFailure("Mutation succeeded with unreadable index")
            } catch {
                precondition(library.loadError != nil,
                             "Mutation failed without publishing the new index error")
            }
            let currentIndex = try Data(contentsOf: indexURL)
            let currentMedia = try Data(contentsOf: store.mediaURL(for: asset))
            let currentThumbnail = try Data(contentsOf: store.thumbnailURL(for: asset))
            precondition(currentIndex == Data("{later-corruption".utf8),
                         "Mutation rewrote an unreadable index")
            precondition(currentMedia == originalMedia,
                         "Mutation changed the saved photo")
            precondition(currentThumbnail == thumbnail,
                         "Mutation changed the saved thumbnail")
            try validIndex.write(to: indexURL, options: .atomic)
            try library.reload()
            precondition(library.loadError == nil && library.items.map(\.id) == [asset.id],
                         "Repair did not recover the original selection")
        }

        // A disappeared index is also uncertain when the saved bytes remain.
        // Do not silently start a new catalog that later reclaims those bytes.
        try FileManager.default.removeItem(at: indexURL)
        do {
            _ = try await library.importItem(PhotosPickerItem(), for: .dock)
            preconditionFailure("Import created a new catalog over orphaned saved media")
        } catch {
            precondition(library.loadError != nil,
                         "Missing index with saved media was not surfaced")
        }
        precondition(!FileManager.default.fileExists(atPath: indexURL.path),
                     "Missing index was silently recreated")
        let mediaAfterMissingIndex = try Data(contentsOf: store.mediaURL(for: asset))
        precondition(mediaAfterMissingIndex == originalMedia,
                     "Missing-index import changed the original photo")
        try validIndex.write(to: indexURL, options: .atomic)
        try library.reload()
        precondition(library.loadError == nil && library.items.map(\.id) == [asset.id],
                     "Missing-index recovery did not restore saved media")

        // On a fresh library, a failure while staging the first import must
        // leave a readable empty index. The next import is then recoverable.
        let freshRoot = root.appendingPathComponent("fresh", isDirectory: true)
        let freshStore = EagleCustomMediaDiskStore(root: freshRoot)
        let initialFreshItems = try freshStore.load()
        precondition(initialFreshItems.isEmpty)
        let freshAssets = freshRoot.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500],
                                              ofItemAtPath: freshAssets.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                   ofItemAtPath: freshAssets.path)
        }
        do {
            _ = try freshStore.save(
                data: originalMedia, temporaryFile: nil, thumbnail: thumbnail,
                format: .png, pixelWidth: 10, pixelHeight: 10,
                duration: nil, for: .dock
            )
            preconditionFailure("Read-only staging unexpectedly accepted the first import")
        } catch {
            precondition(FileManager.default.fileExists(
                atPath: freshRoot.appendingPathComponent("Library.json").path
            ), "First import did not establish the empty recovery catalog")
            let recoveredFreshItems = try freshStore.load()
            precondition(recoveredFreshItems.isEmpty,
                         "Failed first import left an unreadable catalog")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                              ofItemAtPath: freshAssets.path)
        let retriedFirstAsset = try freshStore.save(
            data: originalMedia, temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let recoveredFirstItems = try freshStore.load()
        precondition(recoveredFirstItems.map(\.id) == [retriedFirstAsset.id],
                     "Retry did not recover the first import")

        // Deleting from the library is a separate fact from freeing bytes.
        // The facade must publish the committed selection change and return a
        // partial cleanup result when the Assets directory denies unlink.
        let deleteRoot = root.appendingPathComponent("denied-cleanup", isDirectory: true)
        let deleteStore = EagleCustomMediaDiskStore(root: deleteRoot)
        let deleteAsset = try deleteStore.save(
            data: originalMedia, temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let deleteLibrary = EagleCustomMediaLibrary(store: deleteStore)
        let deleteMedia = deleteStore.mediaURL(for: deleteAsset)
        let deleteAssets = deleteMedia.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500],
                                              ofItemAtPath: deleteAssets.path)
        let cleanupVerified = try deleteLibrary.delete(deleteAsset)
        try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                              ofItemAtPath: deleteAssets.path)
        precondition(!cleanupVerified && deleteLibrary.items.isEmpty &&
                     FileManager.default.fileExists(atPath: deleteMedia.path),
                     "Facade hid the committed selection or unverified cleanup")
    }
}
