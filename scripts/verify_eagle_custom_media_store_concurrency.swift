import Foundation

nonisolated final class ConcurrentSaveResults: @unchecked Sendable {
    private let lock = NSLock()
    private var saved: [EagleCustomMediaAsset] = []
    private var failures: [Error] = []

    func record(_ result: Result<EagleCustomMediaAsset, Error>) {
        lock.lock()
        defer { lock.unlock() }
        switch result {
        case .success(let asset): saved.append(asset)
        case .failure(let error): failures.append(error)
        }
    }

    var snapshot: ([EagleCustomMediaAsset], [Error]) {
        lock.lock()
        defer { lock.unlock() }
        return (saved, failures)
    }
}

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-media-concurrent-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let stores = [EagleCustomMediaDiskStore(root: root), EagleCustomMediaDiskStore(root: root)]
        let payloads = [Data(repeating: 1, count: 40 * 1024 * 1024),
                        Data(repeating: 2, count: 40 * 1024 * 1024)]
        let thumbnail = Data([0xff, 0xd8, 0xff, 0xd9])
        let results = ConcurrentSaveResults()
        let start = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        for index in 0..<2 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                start.wait()
                let result = Result {
                    try stores[index].save(
                        data: payloads[index], temporaryFile: nil, thumbnail: thumbnail,
                        format: .mov, pixelWidth: 10, pixelHeight: 10,
                        duration: 1, for: .dock
                    )
                }
                results.record(result)
                group.leave()
            }
        }
        start.signal()
        start.signal()
        precondition(group.wait(timeout: .now() + 30) == .success)

        let (saved, failures) = results.snapshot
        precondition(failures.isEmpty && saved.count == 2)
        let indexed = try stores[0].load()
        precondition(Set(indexed.map(\.id)) == Set(saved.map(\.id)))
        for asset in indexed {
            let media = stores[0].mediaURL(for: asset)
            let preview = stores[0].thumbnailURL(for: asset)
            precondition(fm.fileExists(atPath: media.path) && fm.fileExists(atPath: preview.path))
        }
        let mediaFiles = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Assets").path)
        precondition(mediaFiles.count == 2, "A successful save left an unindexed or staged file")
        print("PASS: two concurrent saves through distinct store instances preserve both indexed assets")
    }
}
