import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum ComposerPhotoChecks {
    static func makePNG(at url: URL, width: Int, height: Int) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage(),
              let output = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil
              ) else { preconditionFailure("Could not make image fixture") }
        CGImageDestinationAddImage(output, image, nil)
        precondition(CGImageDestinationFinalize(output))
    }

    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "eagle-composer-photo-check-\(UUID().uuidString)", isDirectory: true
        )
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("selected.png")
        try makePNG(at: source, width: 5_000, height: 1)
        var photo: EagleComposerPhoto? = try EagleComposerPhoto.importedCopy(from: source, in: root)
        let copy = photo!.url
        precondition(copy != source && copy.pathExtension == "img")
        try Data([1, 2, 3]).write(to: source)
        let image = try await EagleComposerPhotoDecoder.image(at: copy)
        precondition(image.width == 4_096 && image.height > 0,
                     "Composer did not bound its decoded bitmap")
        photo = nil
        precondition(!fm.fileExists(atPath: copy.path), "Released photo lease retained its copy")

        let panorama = root.appendingPathComponent("panorama.png")
        try makePNG(at: panorama, width: 20_000, height: 1)
        var acceptedPanorama: EagleComposerPhoto? = try EagleComposerPhoto.importedCopy(from: panorama, in: root)
        let panoramaImage = try await EagleComposerPhotoDecoder.image(at: acceptedPanorama!.url)
        precondition(panoramaImage.width == 4_096, "Wide panorama lost support")
        acceptedPanorama = nil

        var replacedPhoto: EagleComposerPhoto? = try EagleComposerPhoto.importedCopy(
            from: panorama, in: root
        )
        let changedPath = replacedPhoto!.url
        let movedOwned = root.appendingPathComponent("moved-owned.img")
        try fm.moveItem(at: changedPath, to: movedOwned)
        let marker = Data([0xca, 0xfe])
        try marker.write(to: changedPath)
        replacedPhoto = nil
        let replacement = try Data(contentsOf: changedPath)
        precondition(replacement == marker && fm.fileExists(atPath: movedOwned.path),
                     "Photo lease removed a replacement file")
        try fm.removeItem(at: changedPath)
        try fm.removeItem(at: movedOwned)

        let invalidDimensions = root.appendingPathComponent("too-wide.png")
        try makePNG(at: invalidDimensions, width: 40_000, height: 1)
        var wide: EagleComposerPhoto? = try EagleComposerPhoto.importedCopy(from: invalidDimensions, in: root)
        do {
            _ = try await EagleComposerPhotoDecoder.image(at: wide!.url)
            preconditionFailure("Excessive source dimensions were decoded")
        } catch let error as EagleComposerError {
            precondition(error == .unsupportedSelection)
        }
        wide = nil

        let malformed = root.appendingPathComponent("malformed.png")
        try Data([0xde, 0xad, 0xbe, 0xef]).write(to: malformed)
        var bad: EagleComposerPhoto? = try EagleComposerPhoto.importedCopy(from: malformed, in: root)
        do {
            _ = try await EagleComposerPhotoDecoder.image(at: bad!.url)
            preconditionFailure("Malformed image was decoded")
        } catch let error as EagleComposerError {
            precondition(error == .unsupportedSelection)
        }
        bad = nil

        let tooLarge = root.appendingPathComponent("too-large.png")
        precondition(fm.createFile(atPath: tooLarge.path, contents: Data([1])))
        let handle = try FileHandle(forWritingTo: tooLarge)
        try handle.truncate(atOffset: UInt64(EagleComposerPhoto.maximumBytes + 1))
        try handle.close()
        do {
            _ = try EagleComposerPhoto.importedCopy(from: tooLarge, in: root)
            preconditionFailure("Oversized photo was accepted")
        } catch let error as EagleComposerError {
            precondition(error == .photoTooLarge)
        }

        let linked = root.appendingPathComponent("linked.png")
        try fm.createSymbolicLink(at: linked, withDestinationURL: invalidDimensions)
        do {
            _ = try EagleComposerPhoto.importedCopy(from: linked, in: root)
            preconditionFailure("Linked photo source was accepted")
        } catch {
            precondition(fm.fileExists(atPath: invalidDimensions.path))
        }

        let cancelled = await Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try EagleComposerPhoto.importedCopy(from: invalidDimensions, in: root)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }.value
        precondition(cancelled)
        let names = try fm.contentsOfDirectory(atPath: root.path)
        precondition(!names.contains(where: { $0.hasPrefix("EagleMatch-") }), "Failed import left a draft")
        print("PASS: Composer photo snapshot bounds compressed bytes, source dimensions, decoded bitmap and lifetime; wide panoramas remain accepted")
    }
}
