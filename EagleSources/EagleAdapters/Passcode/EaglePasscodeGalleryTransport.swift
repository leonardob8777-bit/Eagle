import Foundation
import Darwin

/// Replaceable network calls for passcode catalogs, previews and packages.
nonisolated struct EaglePasscodeGalleryTransport {
    static let maximumCatalogOrPreviewBytes = 1 * 1024 * 1024
    static let maximumPackageBytes = 50 * 1024 * 1024

    let requestData: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let urlData: @Sendable (URL) async throws -> (Data, URLResponse)

    static let live = EaglePasscodeGalleryTransport(
        requestData: { request in
            let (file, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: file) }
            return (try readBoundedData(at: file, maximumBytes: maximumCatalogOrPreviewBytes), response)
        },
        urlData: { url in
            let (file, response) = try await URLSession.shared.download(from: url)
            defer { try? FileManager.default.removeItem(at: file) }
            return (try readBoundedData(at: file, maximumBytes: maximumPackageBytes), response)
        }
    )

    /// URLSession owns the temporary download. Validate its opened descriptor
    /// before allocating memory for catalog, preview, or package parsing.
    static func readBoundedData(at url: URL, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { Darwin.close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_size >= 0 else { throw URLError(.cannotDecodeContentData) }
        guard info.st_size <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }

        let expected = Int(info.st_size)
        var data = Data()
        data.reserveCapacity(expected)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < expected {
            let remaining = min(buffer.count, expected - data.count)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, remaining)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw CocoaError(.fileReadUnknown)
            }
            guard count > 0 else { throw URLError(.cannotDecodeContentData) }
            data.append(contentsOf: buffer.prefix(count))
        }
        var extra: UInt8 = 0
        let extraCount = Darwin.read(descriptor, &extra, 1)
        guard extraCount == 0, fstat(descriptor, &info) == 0,
              info.st_size == expected else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }
}
