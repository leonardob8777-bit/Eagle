import Darwin
import Foundation

/// Reads a completed URLSession download without allocating from an untrusted length.
nonisolated enum EagleBoundedDownloadedData {
    private final class DownloadLimit: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let maximumBytes: Int64
        private let lock = NSLock()
        private var didExceed = false
        private var cancelled = false
        private var task: URLSessionDownloadTask?
        private var completion: CheckedContinuation<(Int32, URLResponse), Error>?

        init(maximumBytes: Int64) {
            self.maximumBytes = maximumBytes
        }

        func start(request: URLRequest,
                   completion: CheckedContinuation<(Int32, URLResponse), Error>) {
            lock.lock()
            self.completion = completion
            let task = URLSession.shared.downloadTask(with: request)
            task.delegate = self
            self.task = task
            let shouldCancel = cancelled
            lock.unlock()
            task.resume()
            if shouldCancel { task.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let task = self.task
            lock.unlock()
            task?.cancel()
        }

        @discardableResult
        private func finish(_ result: Swift.Result<(Int32, URLResponse), Error>) -> Bool {
            lock.lock()
            let continuation = completion
            completion = nil
            task = nil
            lock.unlock()
            continuation?.resume(with: result)
            return continuation != nil
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            guard totalBytesWritten > maximumBytes ||
                    totalBytesExpectedToWrite > maximumBytes else { return }
            lock.lock()
            didExceed = true
            lock.unlock()
            downloadTask.cancel()
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            lock.lock()
            let exceeded = didExceed
            lock.unlock()
            guard !exceeded else {
                finish(.failure(URLError(.dataLengthExceedsMaximum)))
                return
            }
            guard let response = downloadTask.response else {
                finish(.failure(URLError(.badServerResponse)))
                return
            }
            let descriptor = Darwin.open(
                location.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
            )
            guard descriptor >= 0 else {
                finish(.failure(CocoaError(.fileReadNoSuchFile)))
                return
            }
            if !finish(.success((descriptor, response))) { _ = Darwin.close(descriptor) }
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            lock.lock()
            let exceeded = didExceed
            lock.unlock()
            if exceeded {
                finish(.failure(URLError(.dataLengthExceedsMaximum)))
            } else if let error {
                finish(.failure(error))
            } else {
                finish(.failure(URLError(.cannotDecodeContentData)))
            }
        }
    }

    static func fetch(_ request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let limit = DownloadLimit(maximumBytes: Int64(maximumBytes))
        let (descriptor, response) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                limit.start(request: request, completion: continuation)
            }
        } onCancel: {
            limit.cancel()
        }
        defer { _ = Darwin.close(descriptor) }
        try Task.checkCancellation()
        let data = try read(descriptor: descriptor, maximumBytes: maximumBytes)
        try Task.checkCancellation()
        return (data, response)
    }

    static func read(at url: URL, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { _ = Darwin.close(descriptor) }
        return try read(descriptor: descriptor, maximumBytes: maximumBytes)
    }

    private static func read(descriptor: Int32, maximumBytes: Int) throws -> Data {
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
