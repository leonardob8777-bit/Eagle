#!/usr/bin/env python3
"""Exercise Eagle's bounded manual icon preparation using real ImageIO code."""

from pathlib import Path
import os
import struct
import subprocess
import tempfile
import zlib


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/EagleAdapters/IconThemes/EagleIconThemeImagePolicy.swift"
MANAGER = ROOT / "EagleSources/classes/tweaks/darkboard/IconThemeManager.swift"
VIEW = ROOT / "EagleSources/views/tweaks/broken/darkboard/DarkBoardView.swift"


def png(width: int, height: int) -> bytes:
    def chunk(kind: bytes, content: bytes) -> bytes:
        return struct.pack(">I", len(content)) + kind + content + struct.pack(
            ">I", zlib.crc32(kind + content)
        )

    compressor = zlib.compressobj(level=1)
    row = b"\x00" + b"\x30\x50\x80\xff" * width
    image_data = bytearray()
    for _ in range(height):
        image_data.extend(compressor.compress(row))
    image_data.extend(compressor.flush())
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", bytes(image_data))
        + chunk(b"IEND", b"")
    )


def png16_random(width: int, height: int) -> bytes:
    def chunk(kind: bytes, content: bytes) -> bytes:
        return struct.pack(">I", len(content)) + kind + content + struct.pack(
            ">I", zlib.crc32(kind + content)
        )

    compressor = zlib.compressobj(level=1)
    image_data = bytearray()
    for _ in range(height):
        image_data.extend(compressor.compress(b"\x00" + os.urandom(width * 8)))
    image_data.extend(compressor.flush())
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 16, 6, 0, 0, 0))
        + chunk(b"IDAT", bytes(image_data))
        + chunk(b"IEND", b"")
    )


def main() -> None:
    manager = MANAGER.read_text()
    imported = manager.split("    func importSingleIcon(", 1)[1].split("    private func installThemeIcons(", 1)[0]
    assert imported.index("EagleSingleIconArtwork.normalizedPNG(data: data)") < imported.index(
        "pngData.write(to:"
    )
    view = VIEW.read_text()
    manual = view.split("    private func handleImport(", 1)[1].split("    private var hasChosenArtwork", 1)[0]
    assert "EagleSingleIconArtwork.preparedPNG(at: url)" in manual
    assert "Data(contentsOf: url)" not in manual

    fixture = r'''
import Foundation
import ImageIO

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let source = root.appendingPathComponent("large.png")
        let prepared = EagleSingleIconArtwork.preparedPNG(at: source)
        precondition(prepared != nil, "A large but valid PNG was rejected")
        let data = prepared!
        precondition(data.count > 0 && data.count <= EagleSingleIconArtwork.maximumOutputBytes)
        let image = CGImageSourceCreateWithData(data as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil)! as NSDictionary
        let width = (properties[kCGImagePropertyPixelWidth] as! NSNumber).intValue
        let height = (properties[kCGImagePropertyPixelHeight] as! NSNumber).intValue
        precondition(max(width, height) <= EagleSingleIconArtwork.maximumDimension)
        let direct = EagleSingleIconArtwork.normalizedPNG(data: try Data(contentsOf: source))
        precondition(direct != nil && direct!.count <= EagleSingleIconArtwork.maximumOutputBytes,
                     "The manager path failed to normalize the same icon")

        let highPrecisionURL = root.appendingPathComponent("rgba16.png")
        let highPrecisionSource = try Data(contentsOf: highPrecisionURL)
        precondition(highPrecisionSource.count > EagleSingleIconArtwork.maximumOutputBytes,
                     "Fixture must exceed the old fixed PNG output limit")
        guard let highPrecision = EagleSingleIconArtwork.preparedPNG(at: highPrecisionURL) else {
            preconditionFailure("Valid 16-bit icon was rejected instead of scaled")
        }
        precondition(highPrecision.count <= EagleSingleIconArtwork.maximumOutputBytes)
        let highPrecisionImage = CGImageSourceCreateWithData(highPrecision as CFData, nil)!
        let highPrecisionProperties = CGImageSourceCopyPropertiesAtIndex(
            highPrecisionImage, 0, nil
        )! as NSDictionary
        let highPrecisionWidth = (highPrecisionProperties[kCGImagePropertyPixelWidth] as! NSNumber).intValue
        let highPrecisionHeight = (highPrecisionProperties[kCGImagePropertyPixelHeight] as! NSNumber).intValue
        precondition(max(highPrecisionWidth, highPrecisionHeight) <= 768,
                     "High-precision icon did not use the bounded fallback")
        precondition(EagleSingleIconArtwork.normalizedPNG(data: highPrecisionSource) != nil,
                     "Direct manager input rejected a valid 16-bit icon")

        let tooManyPixels = root.appendingPathComponent("too-many-pixels.png")
        precondition(EagleSingleIconArtwork.preparedPNG(at: tooManyPixels) == nil,
                     "A source above 100 megapixels was accepted")
        let oversized = root.appendingPathComponent("oversized.png")
        precondition(EagleSingleIconArtwork.preparedPNG(at: oversized) == nil,
                     "A source above 64 MiB was opened")
        let link = root.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        precondition(EagleSingleIconArtwork.preparedPNG(at: link) == nil,
                     "A symbolic link was accepted")
        let invalid = root.appendingPathComponent("invalid.png")
        try Data([1, 2, 3]).write(to: invalid)
        precondition(EagleSingleIconArtwork.preparedPNG(at: invalid) == nil)
        print("PASS: manual icon downsample, 16-bit fallback, bounded output, direct input, oversized source and symlink")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-single-icon-") as directory:
        temp = Path(directory)
        (temp / "large.png").write_bytes(png(5000, 5000))
        (temp / "rgba16.png").write_bytes(png16_random(1024, 1024))
        (temp / "too-many-pixels.png").write_bytes(png(11000, 10000))
        with (temp / "oversized.png").open("wb") as stream:
            stream.truncate(64 * 1024 * 1024 + 1)
        source = temp / "Checks.swift"
        source.write_text(fixture)
        binary = temp / "check"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(SOURCE), str(source), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=90)
        subprocess.run([str(binary), str(temp)], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    main()
