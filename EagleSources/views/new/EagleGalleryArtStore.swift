import Combine
import CryptoKit
import Darwin
import Foundation
import os

/// Gallery artwork kept on the iPhone, so that a gallery opens with its themes in sight and each one is only
/// downloaded once. iOS may clear it when it needs the room.
nonisolated enum EagleGalleryArtFiles {
    /// The whole file, or only the beginning of an animation, with its first frame.
    enum Part: String { case whole = "", start = "-start" }

    private static let limit = 160 * 1024 * 1024
    /// What has been kept since the last look at the limit.
    private static let added = OSAllocatedUnfairLock(initialState: 0)
    private static let tagName = "eagle.etag"
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("EagleGallery/Art", isDirectory: true)

    private static func file(_ url: URL, _ part: Part) -> URL? {
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(20).map { String(format: "%02x", $0) }.joined()
        return folder?.appendingPathComponent(name + part.rawValue)
    }

    static func has(_ url: URL) -> Bool {
        [Part.whole, .start].contains { part in
            file(url, part).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    static func data(_ url: URL, _ part: Part = .whole) -> Data? {
        guard let file = file(url, part),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe), !data.isEmpty else { return nil }
        // Those in use are the last ones to go.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    static func store(_ data: Data, _ url: URL, _ part: Part = .whole, tag: String? = nil) {
        guard let folder, let file = file(url, part) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil, part == .whole else { return }
        if let tag {
            let bytes = Array(tag.utf8)
            _ = setxattr(file.path, tagName, bytes, bytes.count, 0, 0)
        }
        if let start = Self.file(url, .start) { try? FileManager.default.removeItem(at: start) }
        let isMuch = added.withLock { sum in
            sum += data.count
            guard sum > 20 * 1024 * 1024 else { return false }
            sum = 0
            return true
        }
        if isMuch { Task.detached(priority: .background) { trim() } }
    }

    /// The server's name for the copy that is here, when it is a day since it was last asked about.
    static func tagToCheck(_ url: URL) -> String? {
        guard let file = file(url, .whole),
              let checked = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
              Date().timeIntervalSince(checked) > 24 * 60 * 60 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 200)
        let count = getxattr(file.path, tagName, &bytes, bytes.count, 0, 0)
        return count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : nil
    }

    static func markChecked(_ url: URL) {
        guard let file = file(url, .whole) else { return }
        try? FileManager.default.setAttributes([.creationDate: Date()], ofItemAtPath: file.path)
    }

    /// Those not seen for longest go first.
    static func trim() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys)
        ) else { return }
        let all = files.compactMap { file -> (file: URL, size: Int, used: Date)? in
            guard let values = try? file.resourceValues(forKeys: keys), let size = values.fileSize else { return nil }
            return (file, size, values.contentModificationDate ?? .distantPast)
        }
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        for old in all.sorted(by: { $0.used < $1.used }) where total > limit * 3 / 4 {
            try? FileManager.default.removeItem(at: old.file)
            total -= old.size
        }
    }

    /// The first frame of an animation, as a file of its own, once all of that frame has arrived. It is a small
    /// part of the whole, so it can be seen long before the rest is here.
    static func firstFrame(of data: Data) -> Data? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data? in
            let count = bytes.count
            guard count > 13, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46 else { return nil }
            func colors(_ flags: UInt8) -> Int { flags & 0x80 == 0 ? 0 : 3 << (Int(flags & 7) + 1) }
            // Whether the blocks that begin there end inside what has arrived, and where.
            func end(ofBlocksAt start: Int) -> Int? {
                var at = start
                while at < count {
                    let size = Int(bytes[at])
                    at += size + 1
                    if size == 0 { return at }
                }
                return nil
            }
            var at = 13 + colors(bytes[10])
            while at < count {
                if bytes[at] == 0x21 {
                    guard let next = end(ofBlocksAt: at + 2) else { return nil }
                    at = next
                } else if bytes[at] == 0x2C, at + 9 < count {
                    guard let last = end(ofBlocksAt: at + 11 + colors(bytes[at + 9])) else { return nil }
                    return Data(bytes[..<last]) + [0x3B]
                } else {
                    return nil
                }
            }
            return nil
        }
    }
}

/// The downloads of gallery artwork: one for everywhere on screen that asks for the same, and none left when
/// nobody is waiting for it any more.
nonisolated final class EagleGalleryArtDownloads: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Part: Sendable { case start(Data), whole(Data) }
    typealias Parts = AsyncThrowingStream<Part, Error>

    static let shared = EagleGalleryArtDownloads()

    private final class Job {
        let url: URL
        let task: URLSessionDataTask
        var data = Data()
        /// How much had arrived the last time its first frame was looked for.
        var looked = 0
        var start: Data?
        var waiting: [UUID: Parts.Continuation] = [:]

        init(url: URL, task: URLSessionDataTask) {
            self.url = url
            self.task = task
        }
    }

    private let lock = NSLock()
    private var jobs: [URL: Job] = [:]
    private var session: URLSession!

    private override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        // Each one is kept as a file of its own.
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 35
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    /// Its first frame as soon as that much is here, where it is an animation, and then all of it.
    func parts(of url: URL, urgent: Bool) -> Parts {
        Parts { continuation in
            let id = UUID()
            continuation.onTermination = { [weak self] _ in self?.leave(url, id) }
            lock.lock()
            defer { lock.unlock() }
            let job = jobs[url] ?? {
                let job = Job(url: url, task: session.dataTask(with: url))
                jobs[url] = job
                job.task.resume()
                return job
            }()
            if urgent { job.task.priority = URLSessionTask.highPriority }
            if let start = job.start { continuation.yield(.start(start)) }
            job.waiting[id] = continuation
        }
    }

    /// The first frame of an animation and nothing else.
    static func start(of url: URL) async -> Data? {
        if let known = EagleGalleryArtFiles.data(url, .start) { return known }
        if let whole = EagleGalleryArtFiles.data(url) { return EagleGalleryArtFiles.firstFrame(of: whole) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await EagleBoundedDownloadedData.fetch(request, maximumBytes: 256 * 1024),
              [200, 206].contains((response as? HTTPURLResponse)?.statusCode ?? 0),
              let start = EagleGalleryArtFiles.firstFrame(of: data),
              EagleRemoteMediaValidation.imageDataIsWithinLimit(start) else { return nil }
        EagleGalleryArtFiles.store(start, url, .start)
        return start
    }

    /// What is here has already been shown: a newer one, if the server has it, is for the next time.
    static func renew(_ url: URL) async {
        guard let tag = EagleGalleryArtFiles.tagToCheck(url) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 35
        request.setValue(tag, forHTTPHeaderField: "If-None-Match")
        guard let (data, response) = try? await EagleBoundedDownloadedData.fetch(
            request, maximumBytes: EagleRemoteMediaValidation.maximumBytes
        ), let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 304 {
            EagleGalleryArtFiles.markChecked(url)
        } else if http.statusCode == 200, EagleRemoteMediaValidation.imageDataIsWithinLimit(data) {
            EagleGalleryArtFiles.store(data, url, tag: http.value(forHTTPHeaderField: "ETag"))
        }
    }

    private func leave(_ url: URL, _ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard let job = jobs[url], job.waiting.removeValue(forKey: id) != nil, job.waiting.isEmpty else { return }
        jobs[url] = nil
        job.task.cancel()
    }

    private func job(for task: URLSessionTask) -> Job? {
        lock.lock()
        defer { lock.unlock() }
        return jobs.values.first { $0.task === task }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let isFine = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        completionHandler(
            isFine && response.expectedContentLength <= Int64(EagleRemoteMediaValidation.maximumBytes) ? .allow : .cancel
        )
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let job = job(for: dataTask) else { return }
        guard job.data.count + data.count <= EagleRemoteMediaValidation.maximumBytes else { return dataTask.cancel() }
        job.data.append(data)
        guard job.start == nil, job.data.count - job.looked >= 12 * 1024 else { return }
        job.looked = job.data.count
        guard let start = EagleGalleryArtFiles.firstFrame(of: job.data),
              EagleRemoteMediaValidation.imageDataIsWithinLimit(start) else { return }
        lock.lock()
        job.start = start
        let waiting = job.waiting.values
        lock.unlock()
        waiting.forEach { $0.yield(.start(start)) }
        EagleGalleryArtFiles.store(start, job.url, .start)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = job(for: task) else { return }
        let isFine = error == nil && EagleRemoteMediaValidation.imageDataIsWithinLimit(job.data)
        if isFine {
            EagleGalleryArtFiles.store(
                job.data, job.url, tag: (task.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
            )
        }
        lock.lock()
        let waiting = job.waiting.values
        job.waiting = [:]
        if jobs[job.url] === job { jobs[job.url] = nil }
        lock.unlock()
        for one in waiting {
            if isFine {
                one.yield(.whole(job.data))
                one.finish()
            } else {
                one.finish(throwing: error ?? URLError(.cannotDecodeContentData))
            }
        }
    }
}

/// The artwork of one place on screen: from the iPhone if it is here, and if not, from the server.
@MainActor
final class EagleGalleryArtLoader: ObservableObject {
    enum State {
        case waiting
        /// Its first frame, while the rest arrives.
        case start(Data, UUID)
        case whole(Data, UUID)
        case failed
    }

    @Published private(set) var state = State.waiting
    private var turn = UUID()

    func release() {
        turn = UUID()
        if case .waiting = state { return }
        state = .waiting
    }

    /// `quick` is an animation with the same picture, whose first frame arrives long before `url`.
    func load(_ url: URL, quick: URL?, urgent: Bool, again: Bool) async {
        if case .whole = state, !again { return }
        let turn = UUID()
        self.turn = turn
        if again { state = .waiting }

        let here = await Task.detached(priority: .userInitiated) { () -> (whole: Data?, start: Data?) in
            if url.isFileURL {
                guard EagleRemoteMediaValidation.localFileIsWithinLimit(url),
                      let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                      EagleRemoteMediaValidation.imageDataIsWithinLimit(data) else { return (nil, nil) }
                return (data, nil)
            }
            if let whole = EagleGalleryArtFiles.data(url) { return (whole, nil) }
            return (nil, EagleGalleryArtFiles.data(url, .start))
        }.value
        guard self.turn == turn, !Task.isCancelled else { return }
        if let whole = here.whole {
            state = .whole(whole, turn)
            if !url.isFileURL { Task.detached(priority: .background) { await EagleGalleryArtDownloads.renew(url) } }
            return
        }
        guard !url.isFileURL else { return state = .failed }
        if let start = here.start { state = .start(start, UUID()) }

        var early: Task<Void, Never>?
        if here.start == nil, let quick {
            early = Task { [weak self] in
                let start = await Task.detached(priority: .userInitiated) { await EagleGalleryArtDownloads.start(of: quick) }.value
                guard let self, let start, self.turn == turn, case .waiting = state else { return }
                state = .start(start, UUID())
            }
        }
        defer { early?.cancel() }

        let waits: [UInt64] = [450, 2_000, 5_000, 15_000, 30_000]
        for attempt in 0... {
            do {
                for try await part in EagleGalleryArtDownloads.shared.parts(of: url, urgent: urgent) {
                    guard self.turn == turn else { return }
                    switch part {
                    case .start(let data):
                        if case .waiting = state { state = .start(data, UUID()) }
                    case .whole(let data):
                        state = .whole(data, turn)
                        return
                    }
                }
                // Nobody is waiting for it any more.
                return
            } catch {
                guard !Task.isCancelled, self.turn == turn else { return }
                if attempt > 0 {
                    // With its first frame in sight it keeps trying, for it to move when the network is back.
                    guard case .start = state, let code = (error as? URLError)?.code,
                          code != .cancelled, code != .cannotDecodeContentData else { break }
                }
                try? await Task.sleep(nanoseconds: waits[min(attempt, waits.count - 1)] * 1_000_000)
            }
        }
        guard !Task.isCancelled, self.turn == turn else { return }
        // With its first frame in sight it is only still.
        if case .start = state { return }
        state = .failed
    }
}
