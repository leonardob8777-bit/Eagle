import Darwin
import Foundation

/// Identity of a direct file in Eagle's private storage. A lease checks the
/// pathname before unlinking; an external swap between lstat and unlink is
/// still possible because POSIX does not make that pair atomic.
nonisolated struct EagleOwnedFileIdentity: Sendable, Equatable {
    private let device: dev_t
    private let inode: ino_t

    init?(regularFileAt url: URL) {
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_nlink == 1 else { return nil }
        device = info.st_dev
        inode = info.st_ino
    }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }

    @discardableResult
    func removeIfOwned(at url: URL) -> Bool {
        var current = stat()
        guard Darwin.lstat(url.path, &current) == 0,
              (current.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              current.st_nlink == 1,
              current.st_dev == device,
              current.st_ino == inode else { return false }
        return Darwin.unlink(url.path) == 0
    }
}

/// Reads or copies an untrusted regular file without allocating from its claimed length.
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

    /// Keeps a bounded download as a file so image and archive consumers can
    /// memory-map it. The URLSession temporary path disappears after its
    /// delegate callback; DownloadLimit retains an open descriptor instead.
    static func fetchFile(_ request: URLRequest, maximumBytes: Int) async throws -> (URL, URLResponse) {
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
        let file = try copyToOwnedTemporaryFile(descriptor: descriptor, maximumBytes: maximumBytes)
        do {
            try Task.checkCancellation()
            return (file.url, response)
        } catch {
            removeOwnedFile(file.url, matching: file.identity)
            throw error
        }
    }

    static func read(at url: URL, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { _ = Darwin.close(descriptor) }
        return try read(descriptor: descriptor, maximumBytes: maximumBytes)
    }

    /// PhotosPicker owns its source URL only during transfer. Keep a bounded,
    /// private copy that cannot follow a replaced source or destination link.
    @discardableResult
    static func copyLocalFile(
        _ source: URL, to destination: URL, maximumBytes: Int
    ) throws -> EagleOwnedFileIdentity {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let descriptor = Darwin.open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { _ = Darwin.close(descriptor) }
        try Task.checkCancellation()
        let copied = try copyToOwnedTemporaryFile(
            descriptor: descriptor, maximumBytes: maximumBytes, output: destination
        )
        return EagleOwnedFileIdentity(copied.identity)
    }

    /// Write already bounded in-memory bytes without leaving a partial file
    /// on cancellation or write failure. The descriptor establishes ownership
    /// before the first byte is written; cleanup never removes a replacement.
    @discardableResult
    static func writeLocalData(
        _ data: Data, to destination: URL, maximumBytes: Int
    ) throws -> EagleOwnedFileIdentity {
        guard maximumBytes > 0, data.count <= maximumBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        guard !data.isEmpty else { throw URLError(.cannotDecodeContentData) }
        try Task.checkCancellation()
        let target = Darwin.open(
            destination.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
            S_IRUSR | S_IWUSR
        )
        guard target >= 0 else { throw CocoaError(.fileWriteUnknown) }
        var owned = stat()
        guard fstat(target, &owned) == 0 else {
            _ = Darwin.close(target)
            throw CocoaError(.fileWriteUnknown)
        }
        var finished = false
        var closed = false
        defer {
            if !closed { _ = Darwin.close(target) }
            if !finished { removeOwnedFile(destination, matching: owned) }
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { throw CocoaError(.fileWriteUnknown) }
            var written = 0
            while written < bytes.count {
                try Task.checkCancellation()
                let count = min(64 * 1024, bytes.count - written)
                let n = Darwin.write(target, base.advanced(by: written), count)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw CocoaError(.fileWriteUnknown)
                }
                guard n > 0 else { throw CocoaError(.fileWriteUnknown) }
                written += n
            }
        }
        var outputInfo = stat()
        guard fstat(target, &outputInfo) == 0,
              outputInfo.st_size == data.count else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        let closeResult = Darwin.close(target)
        closed = true
        guard closeResult == 0 else { throw CocoaError(.fileWriteUnknown) }
        finished = true
        return EagleOwnedFileIdentity(owned)
    }

    // Callers that already opened and verified a file can keep reading that
    // same inode without reopening its pathname.
    static func read(descriptor: Int32, maximumBytes: Int) throws -> Data {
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

    /// Return stable bytes from a pinned descriptor. Never map the source:
    /// another writer can truncate that inode after fstat and cause SIGBUS
    /// while a plist decoder or digest walks the mapping. Small files stay in
    /// memory; large files are copied to a private, immediately unlinked inode
    /// and only that copy is mapped. A failed copy or map never falls back to
    /// allocating a near-1-GiB recovery record in memory.
    static func readMapped(descriptor: Int32, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        var before = stat()
        guard fstat(descriptor, &before) == 0,
              (before.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              before.st_size >= 0 else { throw URLError(.cannotDecodeContentData) }
        guard before.st_size <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        let expected = Int(before.st_size)
        guard expected > 0 else { return Data() }

        let inlineLimit = 8 * 1_024 * 1_024
        var scratch: Int32 = -1
        if expected > inlineLimit {
            let name = FileManager.default.temporaryDirectory
                .appendingPathComponent("EagleStableRead-XXXXXX").path
            var template = Array(name.utf8CString)
            scratch = template.withUnsafeMutableBufferPointer { buffer -> Int32 in
                guard let path = buffer.baseAddress else { return -1 }
                return Darwin.mkstemp(path)
            }
            guard scratch >= 0 else { throw CocoaError(.fileReadUnknown) }
            let scratchURL = URL(fileURLWithPath: String(cString: template))
            let identity = EagleOwnedFileIdentity(regularFileAt: scratchURL)
            let unlinked = template.withUnsafeBufferPointer { Darwin.unlink($0.baseAddress) }
            guard unlinked == 0, Darwin.fcntl(scratch, F_SETFD, FD_CLOEXEC) == 0 else {
                _ = identity?.removeIfOwned(at: scratchURL)
                _ = Darwin.close(scratch)
                throw CocoaError(.fileReadUnknown)
            }
        }
        defer { if scratch >= 0 { _ = Darwin.close(scratch) } }

        var data = Data()
        if scratch < 0 { data.reserveCapacity(expected) }
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        var consumed = 0
        while consumed < expected {
            try Task.checkCancellation()
            let amount = min(buffer.count, expected - consumed)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.pread(descriptor, $0.baseAddress, amount, off_t(consumed))
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw CocoaError(.fileReadUnknown)
            }
            guard count > 0 else { throw URLError(.cannotDecodeContentData) }
            if scratch >= 0 {
                var written = 0
                while written < count {
                    try Task.checkCancellation()
                    let result = buffer.withUnsafeBytes {
                        Darwin.write(scratch, $0.baseAddress?.advanced(by: written), count - written)
                    }
                    if result < 0 {
                        if errno == EINTR { continue }
                        throw CocoaError(.fileWriteUnknown)
                    }
                    guard result > 0 else { throw CocoaError(.fileWriteUnknown) }
                    written += result
                }
            } else {
                data.append(contentsOf: buffer.prefix(count))
            }
            consumed += count
        }
        var extra: UInt8 = 0
        var extraCount: Int
        repeat { extraCount = Darwin.pread(descriptor, &extra, 1, off_t(expected)) }
            while extraCount < 0 && errno == EINTR
        var after = stat()
        guard extraCount == 0, fstat(descriptor, &after) == 0,
              after.st_dev == before.st_dev, after.st_ino == before.st_ino,
              after.st_mode == before.st_mode, after.st_nlink == before.st_nlink,
              after.st_size == before.st_size,
              after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec,
              after.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec,
              after.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec else {
            throw URLError(.cannotDecodeContentData)
        }
        guard scratch >= 0 else { return data }
        try Task.checkCancellation()
        var scratchInfo = stat()
        guard Darwin.fsync(scratch) == 0,
              Darwin.fstat(scratch, &scratchInfo) == 0,
              scratchInfo.st_size == expected,
              let mapped = Darwin.mmap(nil, expected, PROT_READ, MAP_PRIVATE, scratch, 0),
              mapped != MAP_FAILED else { throw CocoaError(.fileReadUnknown) }
        return Data(bytesNoCopy: mapped, count: expected, deallocator: .custom { pointer, length in
            _ = Darwin.munmap(pointer, length)
        })
    }

    private static func copyToOwnedTemporaryFile(
        descriptor: Int32, maximumBytes: Int, output requestedOutput: URL? = nil
    ) throws -> (url: URL, identity: stat) {
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_size > 0 else { throw URLError(.cannotDecodeContentData) }
        guard info.st_size <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }

        let output = requestedOutput ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("eagle-download-\(Darwin.getpid())-\(UUID().uuidString)")
        let target = Darwin.open(
            output.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
            S_IRUSR | S_IWUSR
        )
        guard target >= 0 else { throw CocoaError(.fileWriteUnknown) }
        var owned = stat()
        guard fstat(target, &owned) == 0 else {
            _ = Darwin.close(target)
            throw CocoaError(.fileWriteUnknown)
        }
        var finished = false
        var targetClosed = false
        defer {
            if !targetClosed { _ = Darwin.close(target) }
            if !finished { removeOwnedFile(output, matching: owned) }
        }

        let expected = Int(info.st_size)
        var copied = 0
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while copied < expected {
            try Task.checkCancellation()
            let remaining = min(buffer.count, expected - copied)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, remaining)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw CocoaError(.fileReadUnknown)
            }
            guard count > 0 else { throw URLError(.cannotDecodeContentData) }
            var written = 0
            while written < count {
                try Task.checkCancellation()
                let n = buffer.withUnsafeBytes {
                    Darwin.write(target, $0.baseAddress!.advanced(by: written), count - written)
                }
                if n < 0 {
                    if errno == EINTR { continue }
                    throw CocoaError(.fileWriteUnknown)
                }
                guard n > 0 else { throw CocoaError(.fileWriteUnknown) }
                written += n
            }
            copied += count
        }
        var extra: UInt8 = 0
        guard Darwin.read(descriptor, &extra, 1) == 0,
              fstat(descriptor, &info) == 0,
              info.st_size == expected else { throw URLError(.dataLengthExceedsMaximum) }
        var outputInfo = stat()
        guard fstat(target, &outputInfo) == 0,
              outputInfo.st_size == expected else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        let closeResult = Darwin.close(target)
        targetClosed = true
        guard closeResult == 0 else { throw CocoaError(.fileWriteUnknown) }
        finished = true
        return (output, owned)
    }

    /// Only remove the inode created by this copy. The lstat/unlink gap cannot
    /// be made atomic here, but an already replaced path is left untouched.
    static func removeOwnedFile(_ output: URL, matching owned: stat) {
        EagleOwnedFileIdentity(owned).removeIfOwned(at: output)
    }
}
