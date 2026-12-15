#!/usr/bin/env python3
"""Exercise bounded Wallet image imports and exact card-cache path mapping."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletCardSafety.swift"
VIEW = ROOT / "EagleSources/views/tweaks/CardView.swift"


def main() -> None:
    view = VIEW.read_text()
    assert "EagleWalletCardImportReader.read(url)" in view
    assert "CardPhotoPicker(requestID: imageRequestID ?? UUID(), selection: $pickedImage)" in view
    assert "loadFileRepresentation(forTypeIdentifier: imageType)" in view
    assert "EagleWalletCardPickerAdmission.evaluate(" in view
    assert "EagleWalletCardMutationAdmission.allows(" in view
    assert "EagleWalletCardScanAdmission.accepts(" in view
    assert "guard admission != .stale else { return }" in view
    assert "guard admission == .ready, let card else {" in view
    assert "ImagePicker(imageData: $pickedimgdata)" not in view
    assert "EagleWalletCardCachePath.path(for: card.dirpath)" in view
    assert 'replacingOccurrences(of: "pkpass", with: "cache")' not in view
    preview = view.split("    private func previewimg(", 1)[1].split("    private func applyreplace(", 1)[0]
    assert "EagleWalletCardArtworkDecoder.previewFile(" in preview
    assert "EagleWalletCardArtworkDecoder.decode(" in preview
    assert "UIImage(contentsOfFile:" not in preview and "UIImage(data:" not in preview
    assert "PDFDocument(url:" not in preview
    pdf_preview = preview.split('if lower.hasSuffix(".pdf")', 1)[1].split('} else if', 1)[0]
    assert "fileAccess.readCompletePreferLocal(" in pdf_preview
    assert "maximumSize: 16 * 1024 * 1024" in pdf_preview
    assert "PDFDocument(data: data)" in pdf_preview
    apply = view.split("    private func applyreplace(", 1)[1].split("    private func backupifneeded(", 1)[0]
    assert apply.index("EagleWalletCardArtworkDecoder.decode(imgdata)") < apply.index("UIImage(cgImage: decoded)")
    assert apply.index("EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(data)") < apply.index("guard let previous =")
    assert apply.index("EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(data)") < apply.index("backupifneeded(card: card)")
    assert apply.index("EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(data)") < apply.index("fileAccess.writePreferLocal(")

    fixture = r'''
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}

func require(_ condition: Bool, _ message: String) {
    precondition(condition, message)
}

@main struct Verify {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let requestA = UUID()
        let requestB = UUID()
        let cardA = EagleWalletCard(
            id: "same-directory", imgpath: "/cards/one.png",
            dirpath: "/cards/same-directory", bundlename: "Card",
            bgfilename: "one.png"
        )
        let changedCard = EagleWalletCard(
            id: cardA.id, imgpath: "/cards/two.png",
            dirpath: cardA.dirpath, bundlename: cardA.bundlename,
            bgfilename: "two.png"
        )
        let gate = EagleWalletCardPickerAdmission.self
        let mutation = EagleWalletCardMutationAdmission.self
        require(!mutation.allows(selected: cardA, current: [cardA], sandboxReady: false),
                "Lost Prepare must stop a direct Card mutation")
        require(!mutation.allows(selected: cardA, current: [changedCard], sandboxReady: true),
                "A changed card artwork path must stop a direct mutation")
        require(mutation.allows(selected: cardA, current: [cardA], sandboxReady: true),
                "A current card remains editable after Prepare")
        let scanA = UUID()
        let scanB = UUID()
        require(!EagleWalletCardScanAdmission.accepts(
                    receivedRequestID: scanA, activeRequestID: scanA, sandboxReady: false),
                "A scan cannot publish cards after Prepare is lost")
        require(!EagleWalletCardScanAdmission.accepts(
                    receivedRequestID: scanA, activeRequestID: scanB, sandboxReady: true),
                "An older scan cannot overwrite a newer card inventory")
        require(EagleWalletCardScanAdmission.accepts(
                    receivedRequestID: scanB, activeRequestID: scanB, sandboxReady: true),
                "The current scan can publish while Prepare remains ready")
        require(gate.evaluate(receivedRequestID: requestA, activeRequestID: requestB,
                              selected: cardA, current: [cardA], sandboxReady: true) == .stale,
                "Late result A must not apply to request B")
        require(gate.evaluate(receivedRequestID: requestA, activeRequestID: requestA,
                              selected: cardA, current: [changedCard], sandboxReady: true) == .unavailable,
                "A changed image path in the same card folder must not be accepted")
        require(gate.evaluate(receivedRequestID: requestA, activeRequestID: requestA,
                              selected: cardA, current: [cardA], sandboxReady: false) == .unavailable,
                "Lost Wallet access must stop a pending picker result")
        require(gate.evaluate(receivedRequestID: requestA, activeRequestID: requestA,
                              selected: cardA, current: [cardA], sandboxReady: true) == .ready,
                "Current card and request should remain usable")
        let exact = root.appendingPathComponent("exact.png")
        let oversized = root.appendingPathComponent("oversized.png")
        let empty = root.appendingPathComponent("empty.png")
        try Data([1, 2, 3, 4, 5, 6, 7, 8]).write(to: exact)
        try Data([1, 2, 3, 4, 5, 6, 7, 8, 9]).write(to: oversized)
        try Data().write(to: empty)

        switch EagleWalletCardImportReader.read(exact, maximumSize: 8) {
        case .loaded(let data):
            require(data == Data([1, 2, 3, 4, 5, 6, 7, 8]), "Exact limit must load all bytes")
        default:
            preconditionFailure("Exact limit was rejected")
        }
        if case .tooLarge = EagleWalletCardImportReader.read(oversized, maximumSize: 8) {
        } else { preconditionFailure("Oversized image was not rejected") }
        if case .unreadable = EagleWalletCardImportReader.read(empty, maximumSize: 8) {
        } else { preconditionFailure("Empty image was not rejected") }
        if case .unreadable = EagleWalletCardImportReader.read(root.appendingPathComponent("missing"), maximumSize: 8) {
        } else { preconditionFailure("Missing image was not rejected") }

        let ancestor = root.appendingPathComponent("ancestor-pkpass", isDirectory: true)
        let unrelated = root.appendingPathComponent("ancestor-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: ancestor, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let cardDirectory = ancestor.appendingPathComponent("card.pkpass", isDirectory: true)
        let expectedCache = ancestor.appendingPathComponent("card.cache", isDirectory: true)
        let wrongCache = unrelated.appendingPathComponent("card.cache", isDirectory: true)
        try FileManager.default.createDirectory(at: expectedCache, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wrongCache, withIntermediateDirectories: true)
        let mapped = EagleWalletCardCachePath.path(for: cardDirectory.path)
        require(mapped == expectedCache.path, "Only card extension should change")
        require(mapped != cardDirectory.path.replacingOccurrences(of: "pkpass", with: "cache"),
                "Fixture must expose the old global replacement")
        try FileManager.default.removeItem(atPath: mapped)
        require(!FileManager.default.fileExists(atPath: expectedCache.path), "Card cache was not removed")
        require(FileManager.default.fileExists(atPath: wrongCache.path), "Unrelated folder was removed")
        require(EagleWalletCardCachePath.path(for: ancestor.appendingPathComponent("plain").path)
                == ancestor.appendingPathComponent("plain.cache").path,
                "Non-pkpass mapping changed")

        // The old Card path decoded a small JPEG at full resolution and then
        // wrote its PNG even when the result exceeded the readback limit.
        let sourceImage = noiseImage(width: 2700, height: 2700)
        let jpeg = encode(sourceImage, type: UTType.jpeg.identifier as CFString, quality: 0.25)
        let fullPNG = encode(sourceImage, type: UTType.png.identifier as CFString)
        require(jpeg.count < EagleWalletCardImportReader.maximumSize,
                "Fixture JPEG must be accepted by the file importer")
        require(fullPNG.count > EagleWalletCardImportReader.maximumSize,
                "Fixture PNG must exceed Card's readback limit")
        require(!EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(fullPNG),
                "Oversized Card output must be rejected before writing")
        guard let reduced = EagleWalletCardArtworkDecoder.decode(jpeg) else {
            preconditionFailure("Safe Card image did not decode")
        }
        require(max(reduced.width, reduced.height) <= EagleWalletCardArtworkDecoder.maximumDimension,
                "Card image was not downsampled")
        let reducedPNG = encode(reduced, type: UTType.png.identifier as CFString)
        require(EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(reducedPNG),
                "Reduced Card image still exceeds readback limit")
        require(EagleWalletCardArtworkDecoder.decode(jpeg, maximumSourcePixels: 1_000_000) == nil,
                "Excessive source pixel count was accepted")
        let photoURL = root.appendingPathComponent("selected-photo.jpg")
        try jpeg.write(to: photoURL)
        guard let preview = EagleWalletCardArtworkDecoder.previewFile(photoURL) else {
            preconditionFailure("Existing Card artwork could not be previewed")
        }
        require(max(preview.width, preview.height) <= 640,
                "Existing Card preview decoded above its display bound")
        require(EagleWalletCardArtworkDecoder.decode(jpeg, maximumDimension: 640) != nil,
                "VFS-backed Card image cannot use the bounded decoder")
        if case .loaded(let prepared) = EagleWalletCardArtworkDecoder.preparePhotoFile(photoURL) {
            require(EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(prepared),
                    "Photos picker prepared an oversized Card image")
            guard let image = EagleWalletCardArtworkDecoder.decode(prepared) else {
                preconditionFailure("Prepared Photos image is not decodable")
            }
            require(max(image.width, image.height) <= 2048,
                    "Photos picker did not reduce the image before publishing")
        } else { preconditionFailure("Photos file representation did not prepare") }
        let largeValidJPEG = encode(
            noiseImage(width: 4800, height: 4800),
            type: UTType.jpeg.identifier as CFString, quality: 1.0
        )
        require(largeValidJPEG.count > EagleWalletCardImportReader.maximumSize &&
                largeValidJPEG.count <= EagleWalletCardArtworkDecoder.maximumPhotoFileBytes,
                "Fixture needs a valid photo above the Files import limit")
        let largeValidPhoto = root.appendingPathComponent("large-valid-photo.jpg")
        try largeValidJPEG.write(to: largeValidPhoto)
        guard let largePreview = EagleWalletCardArtworkDecoder.previewFile(largeValidPhoto) else {
            preconditionFailure("Existing Card artwork above 16 MiB lost its preview")
        }
        require(max(largePreview.width, largePreview.height) <= 640,
                "Large existing Card artwork decoded at full resolution")
        if case .loaded(let prepared) = EagleWalletCardArtworkDecoder.preparePhotoFile(largeValidPhoto) {
            require(EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(prepared),
                    "Large Photos input did not produce bounded Card artwork")
        } else { preconditionFailure("Valid Photos input above 16 MiB was rejected") }
        let detailedRGBA = encode(
            noiseImage(width: 2048, height: 2048, randomAlpha: true),
            type: UTType.png.identifier as CFString
        )
        require(detailedRGBA.count > EagleWalletCardImportReader.maximumSize &&
                detailedRGBA.count <= EagleWalletCardArtworkDecoder.maximumPhotoFileBytes,
                "Fixture needs a valid detailed RGBA PNG above the output limit")
        let detailedPhoto = root.appendingPathComponent("detailed-rgba.png")
        try detailedRGBA.write(to: detailedPhoto)
        if case .loaded(let prepared) = EagleWalletCardArtworkDecoder.preparePhotoFile(detailedPhoto) {
            require(EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(prepared),
                    "Detailed RGBA Photos input did not produce bounded Card artwork")
            guard let image = EagleWalletCardArtworkDecoder.decode(prepared) else {
                preconditionFailure("Detailed RGBA Photos output is not decodable")
            }
            require(max(image.width, image.height) < 2048,
                    "Detailed RGBA Photos output did not exercise the smaller-size fallback")
        } else { preconditionFailure("Valid detailed RGBA Photos input was rejected") }
        let symlinkPhoto = root.appendingPathComponent("linked-photo.jpg")
        try FileManager.default.createSymbolicLink(at: symlinkPhoto, withDestinationURL: photoURL)
        if case .unreadable = EagleWalletCardArtworkDecoder.preparePhotoFile(symlinkPhoto) {
        } else { preconditionFailure("Photos file symlink was accepted") }
        require(EagleWalletCardArtworkDecoder.previewFile(symlinkPhoto) == nil,
                "Card preview followed a symlink")
        let largePhoto = root.appendingPathComponent("large-photo.jpg")
        try Data().write(to: largePhoto)
        let handle = try FileHandle(forWritingTo: largePhoto)
        try handle.truncate(atOffset: UInt64(EagleWalletCardArtworkDecoder.maximumPhotoFileBytes + 1))
        try handle.close()
        if case .tooLarge = EagleWalletCardArtworkDecoder.preparePhotoFile(largePhoto) {
        } else { preconditionFailure("Photos input over 128 MiB was accepted") }
        require(EagleWalletCardArtworkDecoder.previewFile(largePhoto) == nil,
                "Oversized existing Card artwork entered the preview decoder")
        if case .unreadable = EagleWalletCardArtworkDecoder.preparePhotoFile(empty) {
        } else { preconditionFailure("Empty Photos input was accepted") }
        print("PASS: Card picker identity, large JPEG and detailed RGBA Photos, bounded output and exact cache deletion")
    }

    private static func noiseImage(width: Int, height: Int, randomAlpha: Bool = false) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            arc4random_buf(raw.baseAddress!, raw.count)
        }
        if !randomAlpha {
            for offset in stride(from: 3, to: pixels.count, by: 4) { pixels[offset] = 255 }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: (randomAlpha ? CGImageAlphaInfo.last : .premultipliedLast).rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    private static func encode(_ image: CGImage, type: CFString, quality: Double? = nil) -> Data {
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type, 1, nil)!
        let options: CFDictionary? = quality.map {
            [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary
        }
        CGImageDestinationAddImage(destination, image, options)
        precondition(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-wallet-card-safety-") as directory:
        temp = Path(directory)
        fixture_file = temp / "Verify.swift"
        fixture_file.write_text(fixture)
        binary = temp / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(SOURCE),
            str(ROOT / "EagleSources/EagleServices/Wallet/EagleWalletCardDiscovery.swift"),
            str(fixture_file), "-o", str(binary),
        ], check=True, cwd=ROOT)
        subprocess.run([str(binary), str(temp)], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
