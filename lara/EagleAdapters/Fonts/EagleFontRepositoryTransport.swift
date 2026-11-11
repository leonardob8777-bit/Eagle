import Foundation

/// Replaceable network calls for the existing font repository store.
nonisolated struct EagleFontRepositoryTransport {
    let catalogData: @Sendable (URL) async throws -> Data
    let downloadedFile: @Sendable (URL) async throws -> URL

    static let live = EagleFontRepositoryTransport(
        catalogData: { url in
            let (data, _) = try await URLSession.shared.data(from: url)
            return data
        },
        downloadedFile: { url in
            let (file, _) = try await URLSession.shared.download(from: url)
            return file
        }
    )

    func fetch(_ url: URL) async throws -> Data {
        try await catalogData(url)
    }

    func download(_ url: URL) async throws -> URL {
        try await downloadedFile(url)
    }
}
