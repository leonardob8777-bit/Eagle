import Foundation

/// Opens a theme package and retains its accepted entries for lazy extraction.
/// Parsing and extraction remain synchronous; the caller supplies diagnostics.
nonisolated struct EagleDockGalleryPackageArchive {
    private let archive: ZipArchive
    let files: [ZipEntry]

    init(data: Data, frameCount: Int, log: @escaping @Sendable (String) -> Void) throws {
        // Bound central-directory work before the frame inventory is built.
        let archive = try ZipArchive(data: data, log: log, maximumEntries: 4096)
        self.files = try EagleDockGalleryPackageInventory.frameFiles(
            in: archive.entries, frameCount: frameCount
        )
        self.archive = archive
    }

    func extract(_ entry: ZipEntry) throws -> Data {
        try archive.extract(entry)
    }
}
