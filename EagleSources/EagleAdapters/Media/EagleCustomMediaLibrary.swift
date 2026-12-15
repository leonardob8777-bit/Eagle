import Combine
import Foundation
import PhotosUI
import SwiftUI

/// Observable facade for the app's private library. This does not imply that
/// the imported media has been applied to SpringBoard or Wallet.
@MainActor
final class EagleCustomMediaLibrary: ObservableObject {
    static let shared = EagleCustomMediaLibrary()

    @Published private(set) var items: [EagleCustomMediaAsset] = []
    @Published private(set) var loadError: Error?
    @Published private(set) var importInProgress = false

    private let store: EagleCustomMediaDiskStore

    init(store: EagleCustomMediaDiskStore = .init()) {
        self.store = store
        do {
            items = try store.load()
            // Keep catalog loading authoritative. Cleanup runs at utility
            // priority with a per-pass scan cap and cannot hide valid media.
            let cleanupStore = store
            Task.detached(priority: .utility) {
                _ = try? cleanupStore.reclaimUnreferencedMedia()
            }
        } catch {
            loadError = error
        }
    }

    func reload() throws {
        do {
            items = try store.load()
            loadError = nil
        } catch {
            loadError = error
            throw error
        }
    }

    func importItem(
        _ item: PhotosPickerItem,
        for surface: EagleCustomMediaSurface
    ) async throws -> EagleCustomMediaAsset {
        guard !importInProgress, loadError == nil else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        importInProgress = true
        defer { importInProgress = false }
        let prepared = try await EagleCustomMediaImport.load(item)
        try Task.checkCancellation()
        let store = self.store
        let worker = Task.detached(priority: .userInitiated) {
            try store.save(
                data: prepared.data, temporaryFile: prepared.temporaryFile?.url,
                thumbnail: prepared.thumbnail, format: prepared.format,
                pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight,
                duration: prepared.duration, for: surface
            )
        }
        let asset: EagleCustomMediaAsset
        do {
            asset = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
        } catch {
            // A previously healthy index can become unreadable after this
            // view opened. Keep the mutation's error, but publish the index
            // failure so Import and Apply stop until the library is repaired.
            if !(error is CancellationError) { _ = try? reload() }
            throw error
        }
        // The store committed this asset. If verification fails, reload()
        // publishes the library error for a user retry. Do not retry here and
        // then report an import failure after a transient first read.
        try reload()
        return asset
    }

    func updateEdit(id: UUID, edit: EagleCustomMediaEdit) throws {
        guard !importInProgress, loadError == nil else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        do {
            let updated = try store.updateEdit(id: id, edit: edit)
            items = updated
            loadError = nil
        } catch {
            _ = try? reload()
            throw error
        }
    }

    @discardableResult
    func delete(_ asset: EagleCustomMediaAsset) throws -> Bool {
        guard !importInProgress, loadError == nil else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        do {
            let result = try store.delete(id: asset.id)
            items = result.assets
            loadError = nil
            return result.storageCleanupVerified
        } catch {
            _ = try? reload()
            throw error
        }
    }

    func mediaURL(for asset: EagleCustomMediaAsset) -> URL? {
        try? store.verifiedMediaURL(for: asset)
    }

    func verifiedMediaURL(for asset: EagleCustomMediaAsset) throws -> URL {
        try store.verifiedMediaURL(for: asset)
    }

    func thumbnailURL(for asset: EagleCustomMediaAsset) -> URL? {
        guard items.contains(where: { $0.id == asset.id }) else { return nil }
        return store.thumbnailURL(for: asset)
    }
}
