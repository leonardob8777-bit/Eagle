import Darwin
import Foundation

/// Reads a completed URLSession download without allocating from an untrusted length.
nonisolated enum EagleBoundedDownloadedData {
    static func fetch(_ request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        return (try read(at: file, maximumBytes: maximumBytes), response)
    }

    static func read(at url: URL, maximumBytes: Int) throws -> Data {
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
