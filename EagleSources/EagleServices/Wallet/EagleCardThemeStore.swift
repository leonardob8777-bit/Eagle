import Combine
import CryptoKit
import Foundation
import ImageIO
import UIKit

/// One Wallet card theme as listed in Eagle-Gallery's `catalogs/card-v1.json`.
nonisolated struct EagleRemoteCardTheme: Codable, Equatable, Sendable {
    let id: String
    let names: [String: String]
    let category: String
    let categoryNames: [String: String]
    let image: String
    let sha256: String
    let byteCount: Int
    let width: Int
    let height: Int
    let source: String?
}

/// Rules a card catalog and its images must meet before Eagle shows or applies them.
nonisolated enum EagleRemoteCardThemeCatalog {
    static let url = URL(string: "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/catalogs/card-v1.json")!
    static let imageHost = "raw.githubusercontent.com"
    static let imagePathPrefix = "/leonardob8777-bit/Eagle-Gallery/main/card/themes/"
    static let maximumCatalogBytes = 256 * 1024
    static let maximumImageBytes = 4 * 1024 * 1024
    static let pixelSize = (width: 1200, height: 757)

    /// Built-in designs keep these IDs (favorites and active records); remote ones may not reuse them.
    static func decode(_ data: Data, reservedIDs: Set<String>) throws -> [EagleRemoteCardTheme] {
        struct Catalog: Decodable { let schemaVersion: Int; let themes: [EagleRemoteCardTheme] }
        guard data.count <= maximumCatalogBytes else { throw CocoaError(.fileReadTooLarge) }
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        let ids = catalog.themes.map(\.id)
        guard catalog.schemaVersion == 1, catalog.themes.count <= 200,
              Set(ids).count == ids.count,
              catalog.themes.allSatisfy({ isValid($0) && !reservedIDs.contains($0.id) }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return catalog.themes
    }

    static func isValid(_ theme: EagleRemoteCardTheme) -> Bool {
        isSlug(theme.id) && isSlug(theme.category) &&
            !(theme.names["en"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty &&
            !(theme.categoryNames["en"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty &&
            imageURL(theme) != nil &&
            theme.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil &&
            (1...maximumImageBytes).contains(theme.byteCount) &&
            theme.width == pixelSize.width && theme.height == pixelSize.height
    }

    /// Only a PNG directly under Eagle-Gallery's card/themes/ folder.
    static func imageURL(_ theme: EagleRemoteCardTheme) -> URL? {
        guard let url = URL(string: theme.image), url.scheme == "https", url.host == imageHost,
              url.query == nil, url.fragment == nil,
              url.path.hasPrefix(imagePathPrefix), url.pathExtension.lowercased() == "png" else { return nil }
        let name = String(url.path.dropFirst(imagePathPrefix.count))
        guard !name.isEmpty, !name.contains("/"), !name.contains("..") else { return nil }
        return url
    }

    /// Exact bytes the catalog promised, decoding to a 1200x757 image.
    static func isExpectedImage(_ data: Data, for theme: EagleRemoteCardTheme) -> Bool {
        guard data.count == theme.byteCount,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == theme.sha256,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return width == pixelSize.width && height == pixelSize.height
    }

    /// The file's bytes, only if they are the ones the catalog promised.
    static func expectedImage(at file: URL, for theme: EagleRemoteCardTheme) -> Data? {
        guard let data = try? EagleBoundedDownloadedData.read(at: file, maximumBytes: maximumImageBytes),
              isExpectedImage(data, for: theme) else { return nil }
        return data
    }

    private static func isSlug(_ value: String) -> Bool {
        value.range(of: "^[a-z0-9-]{1,60}$", options: .regularExpression) != nil
    }
}

/// Card themes published in Eagle-Gallery, kept on the iPhone so the gallery works offline.
/// Only images whose bytes match the catalog are shown or applied. Presentation and artwork
/// only: writing to Wallet stays in CardView.
@MainActor
final class EagleCardThemeStore: ObservableObject {
    static let shared = EagleCardThemeStore()

    @Published private(set) var themes: [EagleRemoteCardTheme] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastLoadFailed = false

    /// Decoded, for as many as can be on screen, and by what is in them: a new version is another picture.
    private let faces = NSCache<NSString, UIImage>()
    private var lastRefresh: Date?
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EagleCardThemes", isDirectory: true)
        faces.countLimit = 14
        loadCached()
    }

    /// The picture, if it has already been read.
    func readyFace(for id: String) -> UIImage? {
        theme(id).flatMap { faces.object(forKey: $0.sha256 as NSString) }
    }

    /// The picture, read, checked and decoded away from the main thread.
    func face(for id: String) async -> UIImage? {
        if let ready = readyFace(for: id) { return ready }
        guard let theme = theme(id) else { return nil }
        let file = fileURL(theme)
        let face = await Task.detached(priority: .userInitiated) {
            EagleRemoteCardThemeCatalog.expectedImage(at: file, for: theme)
                .flatMap(UIImage.init(data:))?.preparingForDisplay()
        }.value
        if let face { faces.setObject(face, forKey: theme.sha256 as NSString) }
        return face
    }

    /// The verified PNG bytes, re-read and re-checked from disk.
    func imageData(for id: String) -> Data? {
        theme(id).flatMap { EagleRemoteCardThemeCatalog.expectedImage(at: fileURL($0), for: $0) }
    }

    /// Downloads the catalog and any new or changed image. Keeps what is cached when offline.
    func refresh(force: Bool = false) async {
        guard !isLoading else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 300 { return }
        isLoading = true
        defer { isLoading = false }

        do {
            var request = URLRequest(url: EagleRemoteCardThemeCatalog.url)
            request.timeoutInterval = 20
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await EagleBoundedDownloadedData.fetch(
                request, maximumBytes: EagleRemoteCardThemeCatalog.maximumCatalogBytes
            )
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let catalog = try EagleRemoteCardThemeCatalog.decode(data, reservedIDs: EagleWalletTheme.retiredIDs)

            // The first time, each one shows as soon as it arrives: the most liked is first.
            let isFirst = themes.isEmpty
            if isFirst { await EagleLikes.shared.settle(.card) }
            var ready: [EagleRemoteCardTheme] = []
            for theme in isFirst ? EagleLikes.shared.sortedByLikes(catalog, .card, id: \.id) : catalog {
                if await hasArtwork(for: theme) {
                    ready.append(theme)
                } else if let kept = self.theme(theme.id), imageData(for: theme.id) != nil {
                    // Its new image did not arrive: the one already here stays.
                    ready.append(kept)
                }
                if isFirst { themes = ready }
            }
            if isFirst { ready = catalog.compactMap { theme in ready.first { $0.id == theme.id } } }
            if themes != ready { themes = ready }
            // With some missing, the next visit tries again.
            lastRefresh = ready == catalog ? Date() : nil
            // Nothing usable arrived (images failed): show Try again instead of an endless spinner.
            lastLoadFailed = ready.isEmpty
            saveCatalog(ready)
            removeFiles(except: Set(ready.map(\.sha256)))
        } catch {
            lastLoadFailed = themes.isEmpty && !Task.isCancelled
        }
    }

    // MARK: - Files

    private func theme(_ id: String) -> EagleRemoteCardTheme? { themes.first { $0.id == id } }
    /// Named by its content, so a picture stays as it is until the list that replaces it is ready.
    private func fileURL(_ theme: EagleRemoteCardTheme) -> URL { directory.appendingPathComponent(theme.sha256 + ".png") }
    private var catalogFile: URL { directory.appendingPathComponent("catalog.json") }

    /// It is already on the iPhone, or it is downloaded now.
    private func hasArtwork(for theme: EagleRemoteCardTheme) async -> Bool {
        let file = fileURL(theme), directory = directory
        return await Task.detached(priority: .userInitiated) {
            if EagleRemoteCardThemeCatalog.expectedImage(at: file, for: theme) != nil { return true }
            guard let url = EagleRemoteCardThemeCatalog.imageURL(theme) else { return false }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            guard let (data, response) = try? await EagleBoundedDownloadedData.fetch(
                request, maximumBytes: EagleRemoteCardThemeCatalog.maximumImageBytes
            ), (response as? HTTPURLResponse)?.statusCode == 200,
                  EagleRemoteCardThemeCatalog.isExpectedImage(data, for: theme) else { return false }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Without its file it could not be shown, or applied.
            return (try? data.write(to: file, options: .atomic)) != nil
        }.value
    }

    /// What was there the last time. Its bytes are checked when they are read, before they are shown or applied.
    private func loadCached() {
        guard let data = try? Data(contentsOf: catalogFile),
              let catalog = try? JSONDecoder().decode([EagleRemoteCardTheme].self, from: data) else { return }
        themes = catalog.filter { theme in
            let size = try? fileURL(theme).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return EagleRemoteCardThemeCatalog.isValid(theme) && size == theme.byteCount
                && !EagleWalletTheme.retiredIDs.contains(theme.id)
        }
    }

    private func saveCatalog(_ catalog: [EagleRemoteCardTheme]) {
        guard let data = try? JSONEncoder().encode(catalog) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: catalogFile, options: .atomic)
    }

    private func removeFiles(except keep: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "png" && !keep.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
