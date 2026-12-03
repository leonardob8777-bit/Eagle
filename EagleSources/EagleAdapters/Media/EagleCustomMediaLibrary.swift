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
        guard !importInProgress else { throw EagleCustomMediaError.libraryUnavailable }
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
        let asset = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
        try reload()
        return asset
    }

    func updateEdit(id: UUID, edit: EagleCustomMediaEdit) throws {
        guard !importInProgress else { throw EagleCustomMediaError.libraryUnavailable }
        let updated = try store.updateEdit(id: id, edit: edit)
        items = updated
        loadError = nil
    }

    func delete(_ asset: EagleCustomMediaAsset) throws {
        guard !importInProgress else { throw EagleCustomMediaError.libraryUnavailable }
        items = try store.delete(id: asset.id)
        loadError = nil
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
