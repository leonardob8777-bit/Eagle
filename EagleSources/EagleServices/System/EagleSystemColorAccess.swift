import Combine
import Foundation

/// Access boundary for SystemColor; parsing and temporary-file lifetime stay in the editor.
@MainActor
final class EagleSystemColorAccess: ObservableObject {
    typealias WriteResult = (ok: Bool, message: String)

    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool
    private let overwrite: (_ target: String, _ source: String) -> WriteResult
    private let read: (_ path: String, _ maximumSize: Int) -> Data?

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        ready: @escaping () -> Bool,
        overwrite: @escaping (_ target: String, _ source: String) -> WriteResult,
        read: @escaping (_ path: String, _ maximumSize: Int) -> Data?
    ) {
        self.objectWillChange = objectWillChange
        self.ready = ready
        self.overwrite = overwrite
        self.read = read
    }

    func writeColors(target: String, source: String) -> WriteResult {
        overwrite(target, source)
    }

    func readCompleteColors(path: String, maximumSize: Int) -> Data? {
        read(path, maximumSize)
    }

    private static func boundedLocalRead(at url: URL, expectedSize: Int, maximumSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= maximumSize else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var data = Data()
        do {
            while data.count <= expectedSize {
                let limit = min(1024 * 1024, expectedSize + 1 - data.count)
                guard let chunk = try handle.read(upToCount: limit), !chunk.isEmpty else { break }
                data.append(chunk)
            }
        } catch {
            return nil
        }
        return data.count == expectedSize ? data : nil
    }

    /// The first baseline is retained. A corrupt or oversized existing copy
    /// cannot be replaced silently with a possibly edited system archive.
    func verifiedBaseline(at url: URL, maximumSize: Int) -> Data? {
        guard maximumSize > 0,
              (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              size > 0, size <= Int64(maximumSize),
              let data = Self.boundedLocalRead(at: url, expectedSize: Int(size), maximumSize: maximumSize) else { return nil }
        return data
    }

    func saveBaselineIfMissing(_ bytes: Data, at url: URL, maximumSize: Int) -> Bool {
        guard !bytes.isEmpty, bytes.count <= maximumSize else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) ||
            (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
            return verifiedBaseline(at: url, maximumSize: maximumSize) != nil
        }
        do {
            let directory = url.deletingLastPathComponent()
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
            defer { try? fm.removeItem(at: temporary) }
            try bytes.write(to: temporary, options: .atomic)
            guard verifiedBaseline(at: temporary, maximumSize: maximumSize) == bytes else { return false }
            do {
                try fm.moveItem(at: temporary, to: url)
            } catch {
                return verifiedBaseline(at: url, maximumSize: maximumSize) != nil
            }
            return verifiedBaseline(at: url, maximumSize: maximumSize) == bytes
        } catch {
            return false
        }
    }

    func writeVerifiedColors(
        target: String, previous: Data, desired: Data, maximumSize: Int
    ) -> EagleVerifiedFileTransaction.Outcome {
        guard !previous.isEmpty, !desired.isEmpty,
              previous.count <= maximumSize, desired.count <= maximumSize,
              previous.count == desired.count else { return .unchanged }
        return EagleVerifiedFileTransaction.run(
            previous: previous,
            desired: desired,
            write: { bytes in
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("eagle-system-color-\(UUID().uuidString).car")
                defer { try? FileManager.default.removeItem(at: url) }
                do {
                    try bytes.write(to: url, options: .atomic)
                    return overwrite(target, url.path).ok
                } catch {
                    return false
                }
            },
            read: { read(target, maximumSize) }
        )
    }

    static func legacy(manager: EagleAccessManager) -> EagleSystemColorAccess {
        EagleSystemColorAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.sbxready || manager.vfsready },
            overwrite: { target, source in
                manager.overwriteFile(target: target, source: source)
            },
            read: { path, maximumSize in
                guard maximumSize > 0 else { return nil }
                if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                   let size = (attributes[.size] as? NSNumber)?.int64Value {
                    guard size > 0, size <= Int64(maximumSize) else { return nil }
                    if let data = boundedLocalRead(at: URL(fileURLWithPath: path),
                                                   expectedSize: Int(size), maximumSize: maximumSize) {
                        return data
                    }
                }
                let size = manager.vfssize(path: path)
                guard size > 0, size <= Int64(maximumSize),
                      let data = manager.vfsread(path: path, maxSize: maximumSize),
                      data.count == Int(size) else { return nil }
                return data
            }
        )
    }
}
