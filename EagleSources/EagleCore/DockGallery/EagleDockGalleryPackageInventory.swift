import Foundation

/// The public Dock package's filename rule, isolated from download and UI code.
/// The caller supplies a positive frame count, as the existing catalog gate does.
nonisolated enum EagleDockGalleryPackageInventory {
    static func frameFiles(in entries: [ZipEntry], frameCount: Int) throws -> [ZipEntry] {
        let expected = Set((1...frameCount).map { String(format: "frame%02d.png", $0) })
        let files = entries.filter { !$0.isDirectory }
        guard Set(files.map(\.path)) == expected else { throw URLError(.cannotDecodeContentData) }
        // Reject ZIP expansion before ZipArchive.extract allocates any frame.
        // These are the same per-frame and package byte ceilings used by the
        // cached-frame reader and the Apply receipt.
        let maximumFrameBytes: UInt64 = 16 * 1024 * 1024
        var remainingBytes: UInt64 = 64 * 1024 * 1024
        for file in files {
            guard file.uncompressedSize <= maximumFrameBytes,
                  file.uncompressedSize <= remainingBytes else {
                throw URLError(.cannotDecodeContentData)
            }
            remainingBytes -= file.uncompressedSize
        }
        return files
    }
}
