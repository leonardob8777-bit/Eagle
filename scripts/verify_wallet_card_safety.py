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
    assert "EagleWalletCardCachePath.path(for: card.dirpath)" in view
    assert 'replacingOccurrences(of: "pkpass", with: "cache")' not in view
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

func require(_ condition: Bool, _ message: String) {
    precondition(condition, message)
}

@main struct Verify {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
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
        print("PASS: bounded import, exact cache deletion and safe JPEG-to-PNG Card output")
    }

    private static func noiseImage(width: Int, height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            arc4random_buf(raw.baseAddress!, raw.count)
        }
        for offset in stride(from: 3, to: pixels.count, by: 4) { pixels[offset] = 255 }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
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
            str(SOURCE), str(fixture_file), "-o", str(binary),
        ], check=True, cwd=ROOT)
        subprocess.run([str(binary), str(temp)], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
