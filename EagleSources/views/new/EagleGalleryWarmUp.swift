import Foundation
import Network
import UIKit

/// Gets the galleries ready while the person is still in Home: their lists, their order by likes and the first
/// themes of each one. A gallery then opens on its most liked theme with everything already in sight.
@MainActor
enum EagleGalleryWarmUp {
    /// Island's collection, for as long as Eagle is open.
    static var island: [IslandLiveTheme] = []
    private static var islandReceived: Date?
    private static var started = false

    static func start() {
        guard !started else { return }
        started = true
        Task(priority: .utility) { await run() }
    }

    /// The collection as it was the last time.
    static func savedIsland() async -> [IslandLiveTheme] {
        if island.isEmpty {
            let saved = await Task.detached(priority: .userInitiated) { readIsland() }.value
            if island.isEmpty { island = saved }
        }
        return island
    }

    nonisolated private static func readIsland() -> [IslandLiveTheme] {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let data = try? EagleIslandGalleryCatalogLoader.readCachedCatalog(
                  at: caches.appendingPathComponent("EagleGallery/Island/island-gallery-v1.json"),
                  maximumBytes: 2 * 1024 * 1024
              ),
              let catalog = try? JSONDecoder().decode(EagleIslandGalleryCatalog.self, from: data),
              catalog.isSupported else { return [] }
        return catalog.themes
    }

    /// From the server, unless it has just been asked.
    static func loadIsland(force: Bool) async throws -> EagleIslandGalleryCatalogResult<IslandLiveTheme> {
        if !force, !island.isEmpty, let islandReceived, Date().timeIntervalSince(islandReceived) < 600 {
            return EagleIslandGalleryCatalogResult(themes: island, source: .network)
        }
        // Half a megabyte to read and check: away from what is on screen.
        let result = try await Task.detached(priority: .userInitiated) {
            try await IslandLiveMedia.loadCatalog(force: force)
        }.value
        island = result.themes
        islandReceived = result.source == .network ? Date() : nil
        return result
    }

    private static func run() async {
        // Home comes in first.
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        Task.detached(priority: .background) { EagleGalleryArtFiles.trim() }
        await withTaskGroup(of: Void.self) { group in
            for kind in EagleLikes.Kind.allCases { group.addTask { await EagleLikes.shared.refresh(kind) } }
            group.addTask { await EagleGalleryServices.refreshDock() }
            group.addTask {
                _ = await savedIsland()
                _ = try? await loadIsland(force: false)
            }
        }
        let wallpapers = EagleWallpaperGalleryStore.shared, passcodes = EaglePasscodeGalleryStore.shared
        for _ in 0..<50 where wallpapers.isLoading || passcodes.isLoading {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        let likes = EagleLikes.shared
        let dock = likes.sortedByLikes(EagleGalleryServices.dock.themes, .dock, id: \.id)
        let dockWall = dock.filter { ($0.frameCount > 1) == ((dock.first?.frameCount ?? 0) > 1) }.prefix(8)
        let island = likes.sortedByLikes(island, .island, id: \.id)
        let islandWall = island.filter { $0.isAnimated == island.first?.isAnimated }.prefix(8)
        let walls = beside(likes.sortedByLikes(
            wallpapers.wallpapers.filter { $0.listed && $0.isCompatibleWithCurrentIOS }, .wallpaper, id: \.id
        ))
        let codes = beside(likes.sortedByLikes(passcodes.themes, .passcode, id: \.id))

        var art: [Artwork] = []
        for (place, theme) in dockWall.enumerated() {
            art.append(Artwork(url: theme.presentationPreviewURL, pixels: place == 0 ? 1200 : 600))
        }
        for (place, theme) in islandWall.enumerated() {
            art.append(Artwork(
                url: theme.isAnimated ? theme.previewURL : theme.posterURL,
                quick: theme.isAnimated ? nil : theme.previewURL, pixels: place == 0 ? 1200 : 660
            ))
        }
        art += walls.compactMap { $0.showsURL.map { Artwork(url: $0, pixels: 1200) } }
        art += codes.compactMap { passcodes.previewURL(for: $0).map { Artwork(url: $0, pixels: 1200) } }

        let isFree = await networkIsFree()
        await withTaskGroup(of: Void.self) { group in
            // A few at a time: what the person does meanwhile comes first.
            for (place, artwork) in art.enumerated() {
                if place >= 3 { await group.next() }
                group.addTask { await prepare(artwork, isFree: isFree) }
            }
        }
        if isFree {
            // The ones the galleries open on, so that they also move at once. Then the cards.
            for first in [dockWall.first?.presentationPreviewURL, islandWall.first?.previewURL].compactMap({ $0 }) {
                await download(first)
            }
            await EagleCardThemeStore.shared.refresh()
        }
        for theme in beside(likes.sortedByLikes(EagleWalletTheme.visible, .card, id: \.id)) {
            _ = await EagleCardThemeStore.shared.face(for: theme.id)
        }
    }

    private struct Artwork: Sendable {
        let url: URL
        var quick: URL? = nil
        let pixels: Int
    }

    /// The one in the middle of a carousel and those at its sides: after the last one comes the first.
    private static func beside<Item>(_ items: [Item]) -> [Item] {
        items.count < 4 ? items : [items[0], items[1], items[items.count - 1]]
    }

    /// Draws its first frame. Without a free network only what is small is downloaded.
    private static func prepare(_ artwork: Artwork, isFree: Bool) async {
        guard EagleGalleryFirstFrames.image(for: artwork.url) == nil, !artwork.url.isFileURL else { return }
        let image = await Task.detached(priority: .utility) { () -> CGImage? in
            var data = EagleGalleryArtFiles.data(artwork.url)
            if data == nil, artwork.url.pathExtension.lowercased() == "gif" || artwork.quick != nil {
                data = await EagleGalleryArtDownloads.start(of: artwork.quick ?? artwork.url)
            }
            if data == nil, isFree { data = await download(artwork.url) }
            return data.flatMap { EagleGalleryFrameReader($0, pixels: artwork.pixels) }?.first()
        }.value
        if let image { EagleGalleryFirstFrames.store(image, for: artwork.url) }
    }

    @discardableResult
    nonisolated private static func download(_ url: URL) async -> Data? {
        if let here = EagleGalleryArtFiles.data(url) { return here }
        do {
            for try await part in EagleGalleryArtDownloads.shared.parts(of: url, urgent: false) {
                if case .whole(let data) = part { return data }
            }
        } catch {}
        return nil
    }

    /// Wi-Fi, and without Low Data Mode.
    private static func networkIsFree() async -> Bool {
        let monitor = NWPathMonitor()
        return await withCheckedContinuation { continuation in
            monitor.pathUpdateHandler = { path in
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied && !path.isExpensive && !path.isConstrained)
            }
            monitor.start(queue: DispatchQueue(label: "eagle.gallery.path"))
        }
    }
}
