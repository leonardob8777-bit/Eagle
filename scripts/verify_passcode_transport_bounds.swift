import Foundation

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-passcode-bounds-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let small = root.appendingPathComponent("catalog.json")
        try Data([1, 2, 3]).write(to: small)
        let bytes = try EaglePasscodeGalleryTransport.readBoundedData(at: small, maximumBytes: 3)
        precondition(bytes == Data([1, 2, 3]))

        func rejects(_ url: URL, limit: Int) {
            var failed = false
            do { _ = try EaglePasscodeGalleryTransport.readBoundedData(at: url, maximumBytes: limit) }
            catch { failed = true }
            precondition(failed, "Accepted an invalid or oversized response")
        }
        rejects(small, limit: 2)
        rejects(root, limit: 100)
        let link = root.appendingPathComponent("linked.json")
        try fm.createSymbolicLink(at: link, withDestinationURL: small)
        rejects(link, limit: 100)

        let oversizedCatalog = root.appendingPathComponent("large-catalog.json")
        _ = fm.createFile(atPath: oversizedCatalog.path, contents: nil)
        let catalogHandle = try FileHandle(forWritingTo: oversizedCatalog)
        try catalogHandle.truncate(atOffset: UInt64(EaglePasscodeGalleryTransport.maximumCatalogOrPreviewBytes + 1))
        try catalogHandle.close()
        rejects(oversizedCatalog, limit: EaglePasscodeGalleryTransport.maximumCatalogOrPreviewBytes)

        let oversizedPackage = root.appendingPathComponent("large-theme.passthm")
        _ = fm.createFile(atPath: oversizedPackage.path, contents: nil)
        let packageHandle = try FileHandle(forWritingTo: oversizedPackage)
        try packageHandle.truncate(atOffset: UInt64(EaglePasscodeGalleryTransport.maximumPackageBytes + 1))
        try packageHandle.close()
        rejects(oversizedPackage, limit: EaglePasscodeGalleryTransport.maximumPackageBytes)
        print("PASS: passcode catalog and package reads reject oversized files, symlinks and directories")
    }
}
