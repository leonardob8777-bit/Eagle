import Foundation

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-font-bounds-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let small = root.appendingPathComponent("small.ttf")
        try Data([1, 2, 3]).write(to: small)
        let bytes = try EagleFontRepositoryTransport.readBoundedData(at: small, maximumBytes: 3)
        precondition(bytes == Data([1, 2, 3]))

        func mustReject(_ file: URL, limit: Int) {
            var rejected = false
            do { _ = try EagleFontRepositoryTransport.readBoundedData(at: file, maximumBytes: limit) }
            catch { rejected = true }
            precondition(rejected, "Accepted invalid or oversized font input: \(file.lastPathComponent)")
        }

        mustReject(small, limit: 2)
        mustReject(root, limit: 100)
        let empty = root.appendingPathComponent("empty.ttf")
        try Data().write(to: empty)
        mustReject(empty, limit: EagleFontRepositoryTransport.maximumFontBytes)

        let link = root.appendingPathComponent("link.ttf")
        try fm.createSymbolicLink(at: link, withDestinationURL: small)
        mustReject(link, limit: EagleFontRepositoryTransport.maximumFontBytes)

        let oversized = root.appendingPathComponent("oversized.ttf")
        fm.createFile(atPath: oversized.path, contents: nil)
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: UInt64(EagleFontRepositoryTransport.maximumFontBytes + 1))
        try handle.close()
        mustReject(oversized, limit: EagleFontRepositoryTransport.maximumFontBytes)

        let catalog = root.appendingPathComponent("catalog.json")
        try Data(repeating: 65, count: EagleFontRepositoryTransport.maximumCatalogBytes + 1).write(to: catalog)
        mustReject(catalog, limit: EagleFontRepositoryTransport.maximumCatalogBytes)
        print("PASS: bounded font/catalog reads reject large, empty, directory and symlink inputs")
    }
}
