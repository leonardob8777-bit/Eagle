import Foundation
import CoreText

/// Replaceable network calls for the existing font repository store.
nonisolated struct EagleFontRepositoryTransport {
    let catalogData: @Sendable (URL) async throws -> Data
    let downloadedFile: @Sendable (URL) async throws -> URL

    static let live = EagleFontRepositoryTransport(
        catalogData: { url in
            let (data, response) = try await URLSession.shared.data(from: url)
            try requireSuccess(response)
            return data
        },
        downloadedFile: { url in
            let (file, response) = try await URLSession.shared.download(from: url)
            do {
                try requireSuccess(response)
                try validateFont(at: file)
                return file
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
        }
    )

    static func requireSuccess(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    static func validateFont(at url: URL) throws {
        let data = try Data(contentsOf: url)
        let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData)
        guard CFArrayGetCount(descriptors) > 0 else {
            throw URLError(.cannotDecodeContentData)
        }
    }

    static func isFont(at url: URL) -> Bool {
        (try? validateFont(at: url)) != nil
    }

    func fetch(_ url: URL) async throws -> Data {
        try await catalogData(url)
    }

    func download(_ url: URL) async throws -> URL {
        try await downloadedFile(url)
    }
}
