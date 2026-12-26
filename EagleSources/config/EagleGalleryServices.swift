import Foundation

/// App-owned composition. The screen observes this one lazily created Store.
@MainActor
enum EagleGalleryServices {
    static let dock = EagleDockGalleryStore(
        catalogLoader: EagleDockGalleryCatalogLoader(fetch: { try await EagleSavedDockCatalog.fetch($0) }),
        catalogFailureMessage: {
            EagleLocalization.text(
                en: "The online collection could not be loaded.",
                es: "No se pudo cargar la colección en línea."
            )
        },
        diagnostics: { EagleAppDiagnostics.log }
    )

    /// The gallery opens with the collection of the last time, and this brings the one the server has now.
    static func refreshDock() async {
        await dock.load()
        if EagleSavedDockCatalog.isFromLastTime { await dock.load(force: true) }
    }
}

/// The answer of the server, kept in the phone. It goes through the same checks as one that has just arrived.
@MainActor
enum EagleSavedDockCatalog {
    private(set) static var isFromLastTime = false
    private static let limit = 512 * 1024
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("EagleGallery/dock-v1.json")

    static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let file = file, limit = limit
        if request.cachePolicy == .returnCacheDataElseLoad, let file, let url = request.url,
           let saved = await Task.detached(priority: .userInitiated, operation: { read(file, limit: limit) }).value,
           let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
            isFromLastTime = true
            return (saved, response)
        }
        let (data, response) = try await EagleBoundedDownloadedData.fetch(request, maximumBytes: limit)
        if (response as? HTTPURLResponse)?.statusCode == 200 {
            isFromLastTime = false
            if let file {
                await Task.detached(priority: .utility) {
                    try? FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true
                    )
                    try? data.write(to: file, options: .atomic)
                }.value
            }
        }
        return (data, response)
    }

    nonisolated private static func read(_ file: URL, limit: Int) -> Data? {
        guard let data = try? Data(contentsOf: file), data.count <= limit,
              let themes = try? EagleDockGalleryCatalog.decodeSupportedThemes(from: data), !themes.isEmpty
        else { return nil }
        return data
    }
}
