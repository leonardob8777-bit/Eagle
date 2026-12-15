#!/usr/bin/env python3
"""Exercise the production Island PNG dimension gates before ImageIO decode."""

from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / app_source_path("EagleAdapters/IslandGallery/EagleIslandGalleryPackage.swift")
READER = ROOT / app_source_path("kexploit/pe/EagleIslandFrameReader.h")
SWIFT = PACKAGE.read_text()
NATIVE = READER.read_text()


def png(width: int, height: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data)))

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    # The accepted sample is a complete 1200x500 image. Huge dimensions need
    # not be decoded to exercise the header gate.
    raw = ((b"\0" + bytes(width * 4)) * height
           if (width, height) == (1200, 500) else b"\0\0\0\0\0")
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
            chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


assert "nonisolated enum EagleIslandPNGHeader {" in SWIFT, "RED: Swift lacks a pre-decode PNG header gate"
valid_frames = SWIFT[SWIFT.index("    private static func validFrames("):]
assert (valid_frames.index("EagleIslandPNGHeader.isExpectedFrame(data)") <
        valid_frames.index("UIImage(data: data)")), "Swift header gate must precede UIImage"
assert "eagle_island_has_expected_png_header" in NATIVE, "RED: native reader lacks a PNG header gate"
reader = NATIVE[NATIVE.index("static NSData *eagle_read_verified_gallery_frame("):]
assert reader.index("eagle_gallery_has_expected_png_header(bytes, width, height)") < reader.index("return bytes;"), \
    "Native header gate must precede UIImage's input"
assert "return eagle_gallery_has_expected_png_header(data, 1200, 500);" in NATIVE
assert "2 * 1024 * 1024, 1200, 500" in NATIVE

with tempfile.TemporaryDirectory(prefix="eagle-island-png-preflight-") as directory:
    root = Path(directory)
    valid = root / "valid.png"
    huge = root / "huge.png"
    malformed = root / "malformed.png"
    valid.write_bytes(png(1200, 500))
    huge.write_bytes(png(250_000, 250_000))
    malformed.write_bytes(b"not a PNG" + png(1200, 500)[9:])
    swift_source = root / "Check.swift"
    swift_executable = root / "Check"
    actual = declaration(SWIFT, "nonisolated enum EagleIslandPNGHeader {")
    swift_source.write_text("""
import Foundation

/* ACTUAL */

@main struct Check {
    static func main() throws {
        let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        let good = try Data(contentsOf: paths[0])
        let huge = try Data(contentsOf: paths[1])
        let malformed = try Data(contentsOf: paths[2])
        precondition(EagleIslandPNGHeader.isExpectedFrame(good))
        precondition(!EagleIslandPNGHeader.isExpectedFrame(huge))
        precondition(!EagleIslandPNGHeader.isExpectedFrame(malformed))
        precondition(!EagleIslandPNGHeader.isExpectedFrame(good.prefix(23)))
        print("PASS: Swift Island PNG header accepts 1200x500 and rejects huge, malformed, truncated")
    }
}
""".replace("/* ACTUAL */", actual))
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6",
                    "-strict-concurrency=complete", "-warnings-as-errors",
                    "-parse-as-library", str(swift_source), "-o", str(swift_executable)],
                   check=True)
    subprocess.run([str(swift_executable), str(valid), str(huge), str(malformed)], check=True)

    native_source = root / "Check.m"
    native_executable = root / "CheckNative"
    native_source.write_text(r'''
#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <unistd.h>
#include "EagleIslandFrameReader.h"

static void require(BOOL value, NSString *message) {
    if (!value) { NSLog(@"FAIL: %@", message); exit(1); }
}

int main(int argc, char **argv) { @autoreleasepool {
    NSString *root = [NSString stringWithUTF8String:argv[1]];
    NSData *good = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];
    NSData *huge = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[3]]];
    NSData *malformed = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[4]]];
    require(eagle_island_has_expected_png_header(good), @"valid header");
    require(!eagle_island_has_expected_png_header(huge), @"huge IHDR");
    require(!eagle_island_has_expected_png_header(malformed), @"malformed header");
    require(!eagle_island_has_expected_png_header([good subdataWithRange:NSMakeRange(0, 23)]),
            @"truncated header");

    NSString *frame = [root stringByAppendingPathComponent:@"frame01.png"];
    require([huge writeToFile:frame atomically:YES], @"write huge frame");
    int directoryFD = open(root.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    require(directoryFD >= 0, @"open directory");
    unsigned char expected[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(huge.bytes, (CC_LONG)huge.length, expected);
    require(eagle_island_read_verified_frame(directoryFD, 1, expected) == nil,
            @"receipt-matching huge frame rejected before UIImage");
    close(directoryFD);
    NSLog(@"PASS: native Island PNG header rejects huge, malformed, truncated before UIImage");
    return 0;
} }
''')
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-fmodules", "-framework", "Foundation",
                    "-I", str(READER.parent), str(native_source), "-o", str(native_executable)],
                   check=True)
    subprocess.run([str(native_executable), str(root), str(valid), str(huge), str(malformed)],
                   check=True)
