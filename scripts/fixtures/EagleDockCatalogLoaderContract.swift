import Foundation

// Independent loader contract. Keep the request, response gate and catalog
// decoding here so the fixture can detect changes in the production pipeline.
// The theme's supported-package rules have their own focused verifier.
nonisolated struct PublicDockGalleryCatalog: Decodable, Sendable {
    let schemaVersion: Int
    let themes: [EagleDockGalleryTheme]
}

@MainActor
func publicDockCatalogLoad(
    force: Bool = false,
    fetch: EagleDockGalleryCatalogLoader.Fetch
) async throws -> [EagleDockGalleryTheme] {
    let catalogURL = URL(string: "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/catalogs/dock-v1.json?catalog=21")!
    var request = URLRequest(url: catalogURL)
    request.timeoutInterval = 25
    request.cachePolicy = force ? .reloadIgnoringLocalCacheData : .returnCacheDataElseLoad

    let (data, response) = try await fetch(request)
    guard let status = (response as? HTTPURLResponse)?.statusCode,
          (200..<300).contains(status),
          data.count <= 512 * 1024 else { throw URLError(.badServerResponse) }

    let catalog = try JSONDecoder().decode(PublicDockGalleryCatalog.self, from: data)
    guard catalog.schemaVersion == 1 else { throw URLError(.cannotParseResponse) }
    return catalog.themes.filter { $0.isSupportedPackage }
}
