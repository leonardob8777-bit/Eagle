import Foundation
import ImageIO

@main
enum PhotoSnapshotChecks {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "eagle-photo-snapshot-check-\(UUID().uuidString)", isDirectory: true
        )
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        let gifBytes = try Data(contentsOf: URL(fileURLWithPath: "scripts/fixtures/custom_media_4000.gif"))
        let gifSource = root.appendingPathComponent("source.gif")
        try gifBytes.write(to: gifSource)
        var gifSnapshot: EagleCustomMediaPhotoSnapshot? = try EagleCustomMediaPhotoSnapshot.capture(gifSource)
        let gifCopy = gifSnapshot!.file.url
        precondition(gifCopy.pathExtension == "img")
        precondition(gifCopy.deletingLastPathComponent().lastPathComponent == "EagleMediaDrafts",
                     "Photo drafts must stay outside the shared temporary directory")
        let gifSize = try EagleCustomMediaDecoder.regularFileSize(gifCopy)
        precondition(gifSize == gifBytes.count)
        try Data([0, 1, 2, 3]).write(to: gifSource)
        let importedGIF = try await EagleCustomMediaPhotoTransfer.decode(gifSnapshot!).prepared
        precondition(importedGIF.format == .gif)
        precondition(importedGIF.data == gifBytes, "GIF bytes differ from the validated snapshot")
        precondition(importedGIF.pixelWidth == 4_000 && importedGIF.pixelHeight == 4_000)
        precondition(!importedGIF.thumbnail.isEmpty)
        gifSnapshot = nil
        precondition(!fm.fileExists(atPath: gifCopy.path), "Completed GIF snapshot was retained")

        let pngBytes = try Data(contentsOf: URL(fileURLWithPath:
            "EagleSources/other/media.xcassets/PhotoAuraVortex.imageset/PhotoAuraVortex.png"))
        let pngSource = root.appendingPathComponent("source.png")
        try pngBytes.write(to: pngSource)
        var pngSnapshot: EagleCustomMediaPhotoSnapshot? = try EagleCustomMediaPhotoSnapshot.capture(pngSource)
        let pngCopy = pngSnapshot!.file.url
        try Data([0]).write(to: pngSource)
        let importedPNG = try await EagleCustomMediaPhotoTransfer.decode(pngSnapshot!).prepared
        precondition(importedPNG.format == .png || importedPNG.format == .jpeg)
        precondition(importedPNG.pixelWidth > 0 && importedPNG.pixelHeight > 0)
        precondition(importedPNG.data?.isEmpty == false)
        pngSnapshot = nil
        precondition(!fm.fileExists(atPath: pngCopy.path), "Completed PNG snapshot was retained")

        let tooLarge = root.appendingPathComponent("too-large.png")
        precondition(fm.createFile(atPath: tooLarge.path, contents: Data([0x89])))
        let handle = try FileHandle(forWritingTo: tooLarge)
        try handle.truncate(atOffset: UInt64(EagleCustomMediaPolicy.maxPhotoInputBytes + 1))
        try handle.close()
        do {
            _ = try EagleCustomMediaPhotoSnapshot.capture(tooLarge)
            preconditionFailure("Oversized image source was admitted")
        } catch let error as EagleCustomMediaError {
            precondition(error == .fileTooLarge)
        }

        let drafts = root.appendingPathComponent("drafts", isDirectory: true)
        try fm.createDirectory(at: drafts, withIntermediateDirectories: false)
        let old = drafts.appendingPathComponent(
            "EagleMedia-\(UUID().uuidString)-\(UUID().uuidString).img"
        )
        let active = EagleCustomMediaImportDrafts.photoSnapshotDestination(in: drafts)
        try Data([1]).write(to: old)
        try Data([2]).write(to: active)
        precondition(EagleCustomMediaImportDrafts.pruneOrphans(in: drafts) == 1)
        precondition(!fm.fileExists(atPath: old.path))
        precondition(fm.fileExists(atPath: active.path))

        // The shared tmp directory may contain hundreds of unrelated files.
        // New drafts live in their own directory, so each bounded scan can
        // still reach a stale owned file without repeatedly starting over.
        let crowded = root.appendingPathComponent("crowded", isDirectory: true)
        try fm.createDirectory(at: crowded, withIntermediateDirectories: false)
        for index in 0..<300 {
            try Data([1]).write(to: crowded.appendingPathComponent(
                String(format: "unrelated-%04d.tmp", index)
            ))
        }
        let privateDrafts = try EagleCustomMediaImportDrafts.ownedDirectory(in: crowded)
        precondition(privateDrafts.deletingLastPathComponent() == crowded)
        let abandoned = privateDrafts.appendingPathComponent(
            "EagleMedia-\(UUID().uuidString)-\(UUID().uuidString).img"
        )
        try Data([2]).write(to: abandoned)
        precondition(EagleCustomMediaImportDrafts.pruneOrphans(
            in: privateDrafts, maximumScannedEntries: 256
        ) == 1 && !fm.fileExists(atPath: abandoned.path),
        "Crowded shared tmp prevented cleanup of a private draft")
        let linkedRoot = root.appendingPathComponent("linked-root", isDirectory: true)
        try fm.createDirectory(at: linkedRoot, withIntermediateDirectories: false)
        try fm.createSymbolicLink(
            at: linkedRoot.appendingPathComponent("EagleMediaDrafts", isDirectory: true),
            withDestinationURL: privateDrafts
        )
        precondition((try? EagleCustomMediaImportDrafts.ownedDirectory(in: linkedRoot)) == nil,
                     "An occupied draft directory symlink was accepted")
        try fm.setAttributes([.posixPermissions: 0o722], ofItemAtPath: privateDrafts.path)
        precondition((try? EagleCustomMediaImportDrafts.ownedDirectory(in: crowded)) == nil,
                     "A group/other-writable draft directory was reused")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: privateDrafts.path)

        print("PASS: photo/GIF decode uses a bounded owned snapshot; private draft cleanup resists crowded tmp")
    }
}
