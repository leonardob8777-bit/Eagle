import Foundation

/// Reads and unpacks one passcode theme without retaining its temporary files.
nonisolated enum EaglePasscodePackageImporter {
    static func importImages(
        from url: URL,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> [String: Data] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let data = try Data(contentsOf: url)
        let tempDir = temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let zipPath = tempDir.appendingPathComponent("theme.zip")
        try data.write(to: zipPath)
        try EagleThemeArchiveExtractor.extract(
            at: zipPath,
            to: tempDir,
            archiveLog: EagleAppDiagnostics.log,
            log: { EagleAppDiagnostics.log("(zip) " + $0) }
        )

        return try EaglePasscodeImportedImages.extract(from: tempDir)
    }
}
