import Foundation

// Decoder success is controlled on the host; no other preview behavior is stubbed.
nonisolated struct UIImage {
    let data: Data
    init?(data: Data) {
        guard data == Data("decoded-image-fixture".utf8) else { return nil }
        self.data = data
    }
}

nonisolated enum EagleFileImagePreviewDecoder {
    static func decode(_ data: Data) -> UIImage? { UIImage(data: data) }
}

nonisolated final class SyntheticLargeEngine: EagleVFSReadAccess, @unchecked Sendable {
    let size: Int64 = 128 * 1024 * 1024
    private let lock = NSLock()
    private var reads = 0
    private var largestRequest = 0
    private var largestResponse = 0

    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func fileSize(path: String) -> Int64 { size }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        guard offset >= 0, offset < size, count <= 1024 * 1024 else { return nil }
        let length = min(count, 64 * 1024, Int(size - offset))
        lock.lock()
        reads += 1
        largestRequest = max(largestRequest, count)
        largestResponse = max(largestResponse, length)
        lock.unlock()
        return Data(repeating: 0xA5, count: length)
    }
    func metrics() -> (reads: Int, request: Int, response: Int) {
        lock.lock(); defer { lock.unlock() }
        return (reads, largestRequest, largestResponse)
    }
}

nonisolated final class SyntheticMutatingEngine: EagleVFSReadAccess, @unchecked Sendable {
    let size: Int64 = 2 * 1024 * 1024
    private let lock = NSLock()
    private var reads = 0

    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func fileSize(path: String) -> Int64 { size }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        lock.lock()
        reads += 1
        lock.unlock()
        if offset == 0 { EagleVFSOperationGate.withMutation {} }
        return Data(repeating: 0xA5, count: count)
    }
    var readCount: Int { lock.lock(); defer { lock.unlock() }; return reads }
}

nonisolated final class BrowserLeaseProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var preparing = false
    private var active = 0
    private var starts = 0
    private var ends = 0

    func reservation() -> EagleFileBrowserReadReservation {
        lock.lock()
        let captured = generation
        lock.unlock()
        return EagleFileBrowserReadReservation(
            generation: captured,
            begin: { [self] candidate in
                lock.lock()
                defer { lock.unlock() }
                guard !preparing, generation == candidate else { return false }
                active += 1
                starts += 1
                return true
            },
            end: { [self] in
                lock.lock()
                defer { lock.unlock() }
                precondition(active > 0)
                active -= 1
                ends += 1
            }
        )
    }

    func completePrepare() {
        lock.lock()
        precondition(active == 0)
        generation &+= 1
        lock.unlock()
    }

    func setPreparing(_ value: Bool) {
        lock.lock()
        preparing = value
        lock.unlock()
    }

    func counts() -> (active: Int, starts: Int, ends: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (active, starts, ends)
    }
}

nonisolated final class BrowserReadProbe: EagleVFSReadAccess, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? {
        lock.lock(); calls += 1; lock.unlock()
        return Data("abcd".utf8.prefix(maxSize))
    }
    func fileSize(path: String) -> Int64 {
        lock.lock(); calls += 1; lock.unlock()
        return 4
    }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        lock.lock(); calls += 1; lock.unlock()
        return offset == 0 ? Data("abcd".utf8.prefix(count)) : nil
    }
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }
}

nonisolated final class Backend {
    var calls: [String] = []
    var writes: [(String, Data)] = []
    var readBytes: Data?
    var size: Int64 = -1
    var chunkBytes = Data()
    var failAtOffset: Int64?
    var oversizedChunk = false
    var writeResult = false

    func access() -> EagleFileContentAccess {
        EagleFileContentAccess(
            readOutside: { path, maximum in
                self.calls.append("read:\(path):\(maximum)")
                return self.readBytes.map { Data($0.prefix(maximum)) }
            },
            writeOutside: { path, data in
                self.calls.append("write:\(path):\(data.count)")
                self.writes.append((path, data))
                return self.writeResult
            },
            outsideFileSize: { path in
                self.calls.append("size:\(path)")
                return self.size
            },
            readOutsideChunk: { path, count, offset in
                self.calls.append("chunk:\(path):\(count):\(offset)")
                if self.oversizedChunk { return Data(repeating: 42, count: count + 1) }
                if let fail = self.failAtOffset, offset >= fail { return nil }
                guard offset >= 0, offset < Int64(self.chunkBytes.count) else { return nil }
                let start = Int(offset)
                return Data(self.chunkBytes[start..<min(start + count, self.chunkBytes.count)])
            }
        )
    }
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let neighbor = root.appendingPathComponent("keep.txt")
        let preserved = Data("neighbor stays intact 🦅".utf8)
        try preserved.write(to: neighbor)
        let selected = root.appendingPathComponent("selected.txt")
        let original = Data("Hello, Eagle 👋\nsecond line".utf8)
        try original.write(to: selected)
        let item = EagleFileItem(path: selected.path, isdir: false)
        let outsidePath = "/simulated/outside.txt"

        func expectBytes(_ data: Data, at url: URL) throws {
            let actual = try Data(contentsOf: url)
            precondition(actual == data, "Unexpected bytes at \(url.lastPathComponent)")
        }
        func expectNeighbor() throws { try expectBytes(preserved, at: neighbor) }
        func textPreview(_ loaded: EagleLoadedFile) -> (String, Bool) {
            guard case let .text(value, editable) = loaded.preview else { preconditionFailure("Expected text") }
            return (value, editable)
        }

        let backend = Backend()
        let access = backend.access()
        let localRead = access.read(path: selected.path, readsSandbox: true, maximumSize: 5)
        precondition(localRead == Data(original.prefix(5)) && backend.calls.isEmpty)
        backend.readBytes = original
        let outsideRead = access.read(path: outsidePath, readsSandbox: false, maximumSize: 7)
        precondition(outsideRead == Data(original.prefix(7)))
        precondition(backend.calls == ["read:\(outsidePath):7"])
        backend.calls.removeAll()
        backend.readBytes = nil
        precondition(access.read(path: outsidePath, readsSandbox: false, maximumSize: 11) == nil)
        precondition(backend.calls == ["read:\(outsidePath):11"])

        // A selected VFS write must never fall back to a local overwrite,
        // including when the local route is also available.
        let replacement = Data("VFS replacement 秋".utf8)
        for readsSandbox in [false, true] {
            for success in [false, true] {
                backend.calls.removeAll()
                backend.writes.removeAll()
                backend.writeResult = success
                let result = access.write(
                    path: selected.path, data: replacement,
                    readsSandbox: readsSandbox, writesVFS: true
                )
                precondition(result == success)
                precondition(backend.calls == ["write:\(selected.path):\(replacement.count)"])
                precondition(backend.writes.count == 1 && backend.writes[0].0 == selected.path)
                precondition(backend.writes[0].1 == replacement)
                try expectBytes(original, at: selected)
                try expectNeighbor()
            }
        }
        backend.calls.removeAll()
        precondition(!access.write(path: selected.path, data: replacement, readsSandbox: false, writesVFS: false))
        precondition(backend.calls.isEmpty)
        try expectBytes(original, at: selected)

        let localBytes = Data("Local UTF-8 café 🦅\n".utf8)
        precondition(access.write(path: selected.path, data: localBytes, readsSandbox: true, writesVFS: false))
        try expectBytes(localBytes, at: selected)
        precondition(access.write(path: selected.path, data: Data(), readsSandbox: true, writesVFS: false))
        try expectBytes(Data(), at: selected)
        let invalidDestination = root.appendingPathComponent("missing-parent/file.txt")
        precondition(!access.write(path: invalidDestination.path, data: localBytes, readsSandbox: true, writesVFS: false))
        precondition(!fm.fileExists(atPath: invalidDestination.deletingLastPathComponent().path))
        precondition(backend.calls.isEmpty)
        try original.write(to: selected)
        try expectNeighbor()

        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try fm.createDirectory(at: copies, withIntermediateDirectories: false)
        let unrelated = copies.appendingPathComponent("keep.bin")
        try preserved.write(to: unrelated)
        func expectNoCopy() throws {
            let names = try fm.contentsOfDirectory(atPath: copies.path)
            precondition(names == [unrelated.lastPathComponent], "Partial copy survived or neighboring content was removed")
            try expectBytes(preserved, at: unrelated)
        }
        let sourceURL = access.prepareTemporary(
            item: item, readsSandbox: true, maximumSize: Int64(original.count), temporaryDirectory: copies
        )
        precondition(sourceURL == selected && backend.calls.isEmpty)
        precondition(access.prepareTemporary(
            item: item, readsSandbox: true, maximumSize: Int64(original.count - 1), temporaryDirectory: copies
        ) == nil)
        try expectNoCopy()

        let remoteItem = EagleFileItem(path: outsidePath, isdir: false)
        let chunkSize = 1024 * 1024
        backend.chunkBytes = Data((0..<(chunkSize + 17)).map { UInt8($0 % 251) })
        backend.size = Int64(backend.chunkBytes.count)
        backend.calls.removeAll()
        guard let copied = access.prepareTemporary(
            item: remoteItem, readsSandbox: false, maximumSize: 2 * 1024 * 1024, temporaryDirectory: copies
        ) else { preconditionFailure("Expected a complete copy") }
        precondition(copied.deletingLastPathComponent() == copies && copied.pathExtension == "txt")
        precondition(backend.calls == [
            "size:\(outsidePath)", "chunk:\(outsidePath):\(chunkSize):0", "chunk:\(outsidePath):17:\(chunkSize)",
        ])
        try expectBytes(backend.chunkBytes, at: copied)
        try fm.removeItem(at: copied)
        try expectNoCopy()

        backend.calls.removeAll()
        backend.failAtOffset = Int64(chunkSize)
        precondition(access.prepareTemporary(
            item: remoteItem, readsSandbox: false, maximumSize: 2 * 1024 * 1024, temporaryDirectory: copies
        ) == nil)
        precondition(backend.calls == [
            "size:\(outsidePath)", "chunk:\(outsidePath):\(chunkSize):0", "chunk:\(outsidePath):17:\(chunkSize)",
        ])
        try expectNoCopy()
        backend.failAtOffset = nil
        backend.oversizedChunk = true
        backend.calls.removeAll()
        precondition(access.prepareTemporary(
            item: remoteItem, readsSandbox: false, maximumSize: 2 * 1024 * 1024, temporaryDirectory: copies
        ) == nil)
        precondition(backend.calls == ["size:\(outsidePath)", "chunk:\(outsidePath):\(chunkSize):0"])
        try expectNoCopy()
        backend.oversizedChunk = false
        for invalidSize: Int64 in [-1, 0, 2049] {
            backend.size = invalidSize
            backend.calls.removeAll()
            precondition(access.prepareTemporary(
                item: remoteItem, readsSandbox: false, maximumSize: 2048, temporaryDirectory: copies
            ) == nil)
            precondition(backend.calls == ["size:\(outsidePath)"])
            try expectNoCopy()
        }

        backend.calls.removeAll()
        let localPreview = access.load(item: item, readsSandbox: true)
        let localText = textPreview(localPreview)
        precondition(localText.0 == String(decoding: original, as: UTF8.self) && localText.1)
        precondition(localPreview.text == localText.0 && localPreview.editable && backend.calls.isEmpty)
        let textLimit = 2 * 1024 * 1024
        backend.readBytes = original
        backend.size = Int64(original.count)
        let remotePreview = access.load(item: remoteItem, readsSandbox: false)
        let remoteText = textPreview(remotePreview)
        precondition(remoteText.0 == localText.0 && remoteText.1 && remotePreview.editable)
        precondition(backend.calls == ["read:\(outsidePath):\(textLimit + 1)", "size:\(outsidePath)"])
        for incompleteSize in [-1, Int64(original.count + 1)] {
            backend.size = incompleteSize
            backend.calls.removeAll()
            let incomplete = access.load(item: remoteItem, readsSandbox: false)
            let result = textPreview(incomplete)
            precondition(!result.1 && !incomplete.editable)
            precondition(result.0 == localText.0 + "\n\nFile could not be read completely. Editing is disabled.")
            precondition(incomplete.text == localText.0)
            precondition(backend.calls == ["read:\(outsidePath):\(textLimit + 1)", "size:\(outsidePath)"])
        }
        backend.readBytes = Data(repeating: 65, count: textLimit + 1)
        backend.size = Int64(textLimit + 1)
        backend.calls.removeAll()
        let limited = access.load(item: remoteItem, readsSandbox: false)
        let limitedText = textPreview(limited)
        precondition(!limitedText.1 && !limited.editable && limited.text.utf8.count == textLimit)
        precondition(limitedText.0 == limited.text + "\n\nPreview limited to 2 MiB. Editing is disabled.")
        precondition(backend.calls == ["read:\(outsidePath):\(textLimit + 1)", "size:\(outsidePath)"])

        backend.readBytes = Data()
        backend.size = 0
        backend.calls.removeAll()
        let empty = access.load(item: remoteItem, readsSandbox: false)
        let emptyText = textPreview(empty)
        precondition(emptyText.0 == "(empty file)" && emptyText.1 && empty.editable && empty.text.isEmpty)
        backend.readBytes = nil
        backend.calls.removeAll()
        let unreadable = access.load(item: remoteItem, readsSandbox: false)
        guard case let .error(message) = unreadable.preview else { preconditionFailure("Expected a read error") }
        precondition(message == "Failed to read file." && !unreadable.editable)
        precondition(backend.calls == ["read:\(outsidePath):\(textLimit + 1)"])

        backend.calls.removeAll()
        backend.readBytes = Data("decoded-image-fixture".utf8)
        let imagePath = "/simulated/photo.PNG"
        let image = access.load(item: EagleFileItem(path: imagePath, isdir: false), readsSandbox: false)
        guard case let .image(decoded) = image.preview else { preconditionFailure("Expected image decoding") }
        precondition(decoded.data == backend.readBytes && !image.editable)
        precondition(backend.calls == ["read:\(imagePath):\(8 * 1024 * 1024)"])
        try expectBytes(original, at: selected)
        try expectNeighbor()
        try expectNoCopy()

        // The selected engine serves a 128 MiB VFS export in partial 64 KiB
        // responses. The fixture never allocates the full file in memory.
        let largeEngine = SyntheticLargeEngine()
        let ticket = EagleFileBrowserReadTicket()
        let browser = EagleFileBrowserContentAccess.make(
            snapshot: EagleFileBrowserReadSnapshot(engine: largeEngine, isVFSReady: true),
            ticket: ticket
        )
        let largeItem = EagleFileItem(path: "/simulated/large.bin", isdir: false)
        guard let largeURL = browser.prepareTemporary(
            item: largeItem, readsSandbox: false,
            maximumSize: largeEngine.size, temporaryDirectory: copies
        ) else { preconditionFailure("Bounded VFS export failed") }
        defer { try? fm.removeItem(at: largeURL) }
        let largeSize = try fm.attributesOfItem(atPath: largeURL.path)[.size] as? NSNumber
        precondition(largeSize?.int64Value == largeEngine.size)
        let largeHandle = try FileHandle(forReadingFrom: largeURL)
        defer { try? largeHandle.close() }
        let firstBytes = try largeHandle.read(upToCount: 4)
        precondition(firstBytes == Data(repeating: 0xA5, count: 4))
        try largeHandle.seek(toOffset: UInt64(largeEngine.size - 4))
        let lastBytes = try largeHandle.read(upToCount: 4)
        precondition(lastBytes == Data(repeating: 0xA5, count: 4))
        let metrics = largeEngine.metrics()
        precondition(metrics.reads == 2048 && metrics.request <= 1024 * 1024 &&
                     metrics.response <= 64 * 1024)
        precondition(browser.prepareTemporary(
            item: largeItem, readsSandbox: false,
            maximumSize: largeEngine.size - 1, temporaryDirectory: copies
        ) == nil)

        // An Eagle VFS write during a chunk invalidates the export. The
        // incomplete temporary file is removed before it can be shared.
        let mutatingEngine = SyntheticMutatingEngine()
        let changing = EagleFileBrowserContentAccess.make(
            snapshot: EagleFileBrowserReadSnapshot(engine: mutatingEngine, isVFSReady: true),
            ticket: EagleFileBrowserReadTicket()
        )
        precondition(changing.prepareTemporary(
            item: EagleFileItem(path: "/simulated/changing.bin", isdir: false),
            readsSandbox: false, maximumSize: mutatingEngine.size,
            temporaryDirectory: copies
        ) == nil)
        precondition(mutatingEngine.readCount == 1)
        let copyNames = try fm.contentsOfDirectory(atPath: copies.path)
        precondition(Set(copyNames) == Set([unrelated.lastPathComponent, largeURL.lastPathComponent]),
                     "Invalidated export left a partial temporary file")

        let lease = BrowserLeaseProbe()
        let readProbe = BrowserReadProbe()
        let oldSnapshot = EagleFileBrowserReadSnapshot(
            engine: readProbe, isVFSReady: true, nativeReservation: lease.reservation()
        )
        let oldAccess = EagleFileBrowserContentAccess.make(
            snapshot: oldSnapshot, ticket: EagleFileBrowserReadTicket()
        )
        let probePath = "/simulated/browser.txt"
        precondition(oldAccess.read(path: probePath, readsSandbox: false, maximumSize: 4) == Data("abcd".utf8))
        let probeItem = EagleFileItem(path: probePath, isdir: false)
        guard let probeCopy = oldAccess.prepareTemporary(
            item: probeItem, readsSandbox: false, maximumSize: 4, temporaryDirectory: copies
        ) else { preconditionFailure("Current-session export failed") }
        let copiedProbe = try Data(contentsOf: probeCopy)
        precondition(copiedProbe == Data("abcd".utf8))
        try fm.removeItem(at: probeCopy)
        precondition(readProbe.callCount == 3)

        lease.completePrepare()
        let callsBeforeStale = readProbe.callCount
        precondition(oldAccess.read(path: probePath, readsSandbox: false, maximumSize: 4) == nil)
        precondition(oldAccess.prepareTemporary(
            item: probeItem, readsSandbox: false, maximumSize: 4, temporaryDirectory: copies
        ) == nil)
        precondition(readProbe.callCount == callsBeforeStale)
        precondition(!oldSnapshot.withCurrentNativeSession(failure: false) { true })
        let injectedSnapshot = EagleFileBrowserReadSnapshot(engine: readProbe, isVFSReady: true)
        precondition(!injectedSnapshot.withCurrentNativeSession(failure: false) { true })

        let busySnapshot = EagleFileBrowserReadSnapshot(
            engine: readProbe, isVFSReady: true, nativeReservation: lease.reservation()
        )
        let busyAccess = EagleFileBrowserContentAccess.make(
            snapshot: busySnapshot, ticket: EagleFileBrowserReadTicket()
        )
        lease.setPreparing(true)
        precondition(busyAccess.read(path: probePath, readsSandbox: false, maximumSize: 4) == nil)
        lease.setPreparing(false)
        precondition(readProbe.callCount == callsBeforeStale)
        precondition(busySnapshot.withCurrentNativeSession(failure: false) { true })

        let cancelledTicket = EagleFileBrowserReadTicket()
        cancelledTicket.cancel()
        let cancelledAccess = EagleFileBrowserContentAccess.make(
            snapshot: busySnapshot, ticket: cancelledTicket
        )
        let startsBeforeCancel = lease.counts().starts
        precondition(cancelledAccess.read(path: probePath, readsSandbox: false, maximumSize: 4) == nil)
        precondition(lease.counts().starts == startsBeforeCancel)
        let counts = lease.counts()
        precondition(counts.active == 0 && counts.starts == counts.ends)

        print("PASS: local/outside reads, VFS write priority, bounded export and cleanup, stale/busy/cancelled browser leases, complete/limited/unknown previews; scratch neighbors preserved")
    }
}
