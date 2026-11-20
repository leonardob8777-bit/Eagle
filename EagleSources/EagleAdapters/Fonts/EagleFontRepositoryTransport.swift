import Foundation
import CoreText

/// Replaceable network calls for the existing font repository store.
nonisolated struct EagleFontRepositoryTransport {
    let catalogData: @Sendable (URL) async throws -> Data
    let downloadedFile: @Sendable (URL) async throws -> URL
    let validateFile: @Sendable (URL, URL) throws -> Void
    let requiresIOSPreparation: @Sendable (URL) -> Bool

    init(
        catalogData: @escaping @Sendable (URL) async throws -> Data,
        downloadedFile: @escaping @Sendable (URL) async throws -> URL,
        validateFile: @escaping @Sendable (URL, URL) throws -> Void = { file, _ in
            try EagleFontRepositoryTransport.validateFont(at: file)
        },
        requiresIOSPreparation: @escaping @Sendable (URL) -> Bool = { _ in false }
    ) {
        self.catalogData = catalogData
        self.downloadedFile = downloadedFile
        self.validateFile = validateFile
        self.requiresIOSPreparation = requiresIOSPreparation
    }

    static let live = makeLive()

    static func makeLive(bundle: Bundle = .main, documentsDirectory: URL? = nil) -> Self {
        EagleFontRepositoryTransport(
        catalogData: { url in
            if url.absoluteString == EagleFontRepositorySettings.bundledURL {
                return try EagleBundledFontCatalog.data(bundle: bundle, documentsDirectory: documentsDirectory)
            }
            let (data, response) = try await URLSession.shared.data(from: url)
            try requireSuccess(response)
            return data
        },
        downloadedFile: { url in
            if url.scheme == "eagle-font-cache" {
                return try EagleBundledFontCatalog.copySavedFont(at: url, documentsDirectory: documentsDirectory)
            }
            guard !url.isFileURL else { throw URLError(.unsupportedURL) }
            let (file, response) = try await URLSession.shared.download(from: url)
            do {
                try requireSuccess(response)
                try validateFont(at: file)
                try EagleBundledFontCatalog.validateOfficialDownload(file, source: url, bundle: bundle)
                return file
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
        },
        validateFile: { file, source in
            try validateFont(at: file)
            try EagleBundledFontCatalog.validateOfficialDownload(file, source: source, bundle: bundle)
        },
        requiresIOSPreparation: { source in
            // A missing or malformed bundled policy must not enable applying
            // an upstream candidate through a custom catalog or cache entry.
            (try? EagleBundledFontCatalog.requiresIOSPreparation(source: source, bundle: bundle)) ?? true
        }
        )
    }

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
