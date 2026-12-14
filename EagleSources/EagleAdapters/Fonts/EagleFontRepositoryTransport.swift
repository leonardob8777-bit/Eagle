import Foundation
import CoreText
import Darwin

/// Replaceable network calls for the existing font repository store.
nonisolated struct EagleFontRepositoryTransport {
    static let maximumFontBytes = 64 * 1024 * 1024
    static let maximumCatalogBytes = 2 * 1024 * 1024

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
            let (data, response) = try await EagleBoundedDownloadedData.fetch(
                URLRequest(url: url), maximumBytes: maximumCatalogBytes
            )
            try requireSuccess(response)
            guard !data.isEmpty else { throw URLError(.cannotDecodeContentData) }
            return data
        },
        downloadedFile: { url in
            if url.scheme == "eagle-font-cache" {
                return try EagleBundledFontCatalog.copySavedFont(at: url, documentsDirectory: documentsDirectory)
            }
            guard !url.isFileURL else { throw URLError(.unsupportedURL) }
            let (file, response) = try await EagleBoundedDownloadedData.fetchFile(
                URLRequest(url: url), maximumBytes: maximumFontBytes
            )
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
        let data = try readBoundedData(at: url, maximumBytes: maximumFontBytes)
        let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData)
        guard CFArrayGetCount(descriptors) > 0 else {
            throw URLError(.cannotDecodeContentData)
        }
    }

    /// Read only a regular file through the opened descriptor. This bounds
    /// memory before CoreText or JSON parsing and rejects symlink swaps.
    static func readBoundedData(at url: URL, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { close(descriptor) }

        var fileInfo = stat()
        guard fstat(descriptor, &fileInfo) == 0,
              (fileInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              fileInfo.st_size > 0 else { throw URLError(.cannotDecodeContentData) }
        guard fileInfo.st_size <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }

        let expected = Int(fileInfo.st_size)
        var contents = Data()
        contents.reserveCapacity(expected)
        var buffer = [UInt8](repeating: 0, count: min(expected, 64 * 1024))
        while contents.count < expected {
            let remaining = min(buffer.count, expected - contents.count)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, remaining)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw CocoaError(.fileReadUnknown)
            }
            guard count > 0 else { throw URLError(.cannotDecodeContentData) }
            contents.append(contentsOf: buffer.prefix(count))
        }
        var extra: UInt8 = 0
        let extraCount = Darwin.read(descriptor, &extra, 1)
        guard extraCount == 0, fstat(descriptor, &fileInfo) == 0,
              fileInfo.st_size == expected else { throw URLError(.dataLengthExceedsMaximum) }
        return contents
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
