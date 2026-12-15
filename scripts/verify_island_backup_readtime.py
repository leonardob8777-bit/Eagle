#!/usr/bin/env python3
"""A replaced recovered backup cannot provide unverified Island pixels."""

from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

from eagle_project_paths import app_source_path

ROOT = Path(__file__).resolve().parents[1]
NATIVE = (ROOT / app_source_path("kexploit/pe/rc.m")).read_text()
HEADER = ROOT / app_source_path("kexploit/pe/EagleIslandFrameReader.h")
old_native = subprocess.check_output([
    "git", "show", "7f1e6051:EagleSources/kexploit/pe/rc.m"
], cwd=ROOT, text=True)
assert "[NSData dataWithContentsOfFile:file]" in old_native, \
    "Historical red path no longer matches the frozen source"
assert "eagle_island_read_verified_frame(directoryFD, index, expectedHashes[index - 1])" in NATIVE


def png(color: bytes) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))

    scanline = b"\0" + color * 1200
    return (b"\x89PNG\r\n\x1a\n" +
            chunk(b"IHDR", struct.pack(">IIBBBBB", 1200, 500, 8, 6, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(scanline * 500, 9)) + chunk(b"IEND", b""))


SOURCE = r'''
#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include "EagleIslandFrameReader.h"

static void require(BOOL value, NSString *label) {
    if (!value) { NSLog(@"FAIL: %@", label); exit(1); }
}

int main(int argc, char **argv) { @autoreleasepool {
    NSString *root = [NSString stringWithUTF8String:argv[1]];
    NSString *backup = [root stringByAppendingPathComponent:
        @".previous-singularity-live-00000000-0000-0000-0000-000000000001"];
    NSString *moved = [root stringByAppendingPathComponent:@".moved-original"];
    NSString *frame = [backup stringByAppendingPathComponent:@"frame01.png"];
    NSData *original = [NSData dataWithContentsOfFile:
        [NSString stringWithUTF8String:argv[2]]];
    NSData *replacement = [NSData dataWithContentsOfFile:
        [NSString stringWithUTF8String:argv[3]]];
    require(mkdir(backup.fileSystemRepresentation, 0700) == 0, @"backup directory");
    require([original writeToFile:frame atomically:YES], @"original frame");
    unsigned char expected[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(original.bytes, (CC_LONG)original.length, expected);
    int fd = open(backup.fileSystemRepresentation,
                  O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    require(fd >= 0, @"open original backup");
    require([eagle_island_read_verified_frame(fd, 1, expected) isEqualToData:original],
            @"original verified frame");
    close(fd);

    require(rename(backup.fileSystemRepresentation, moved.fileSystemRepresentation) == 0,
            @"replace backup pathname");
    require(mkdir(backup.fileSystemRepresentation, 0700) == 0, @"replacement directory");
    require([replacement writeToFile:frame atomically:YES], @"replacement frame");
    fd = open(backup.fileSystemRepresentation,
              O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    require(fd >= 0, @"open replacement backup");
    require(eagle_island_read_verified_frame(fd, 1, expected) == nil,
            @"same-size replacement rejected at native point of use");
    close(fd);
    NSLog(@"PASS: moved backup path cannot substitute a different valid 1200x500 PNG");
    return 0;
} }
'''

with tempfile.TemporaryDirectory(prefix="eagle-island-backup-readtime-") as folder:
    root = Path(folder)
    first = root / "first.png"
    second = root / "second.png"
    first.write_bytes(png(bytes((32, 128, 255, 255))))
    second.write_bytes(png(bytes((255, 32, 128, 255))))
    for candidate in (first, second):
        result = subprocess.run(
            ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(candidate)],
            check=True, capture_output=True, text=True, timeout=15,
        )
        assert "pixelWidth: 1200" in result.stdout and "pixelHeight: 500" in result.stdout
    source = root / "Check.m"
    binary = root / "Check"
    source.write_text(SOURCE)
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-fmodules", "-framework", "Foundation",
        "-I", str(HEADER.parent), str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), str(root), str(first), str(second)], check=True, timeout=20)
