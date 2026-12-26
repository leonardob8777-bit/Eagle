import Foundation

/// Replaceable network calls for passcode catalogs, previews and packages.
nonisolated struct EaglePasscodeGalleryTransport {
    static let maximumCatalogOrPreviewBytes = 1 * 1024 * 1024
    static let maximumPackageBytes = 50 * 1024 * 1024

    let requestData: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let urlData: @Sendable (URL) async throws -> (Data, URLResponse)
    /// Where the last collection is kept, to open the gallery with while the server answers.
    var savedCatalogURL: @Sendable () -> URL? = { nil }

    static let live = EaglePasscodeGalleryTransport(
        requestData: { try await EagleBoundedDownloadedData.fetch($0, maximumBytes: maximumCatalogOrPreviewBytes) },
        urlData: { try await EagleBoundedDownloadedData.fetch(URLRequest(url: $0), maximumBytes: maximumPackageBytes) },
        savedCatalogURL: {
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("EagleGallery/passcode-v1.json")
        }
    )
}
