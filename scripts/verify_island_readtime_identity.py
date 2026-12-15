#!/usr/bin/env python3
"""Exercise the production Island frame reader with a swapped valid frame."""
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]


def png(color):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    raw = (b'\0' + bytes(color) * 1200) * 500
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1200, 500, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


native = (repo / app_source_path('kexploit/pe/rc.m')).read_text()
header = repo / app_source_path('kexploit/pe/EagleIslandFrameReader.h')
executor = (repo / app_source_path('EagleAdapters/Access/EagleIslandGalleryExecutor.swift')).read_text()
package = (repo / app_source_path('EagleAdapters/IslandGallery/EagleIslandGalleryPackage.swift')).read_text()
custom = (repo / app_source_path('EagleAdapters/Media/EagleCustomMediaFramePackage.swift')).read_text()


def block(marker):
    start = native.index(marker)
    opening = native.index('{', start)
    end, depth = opening + 1, 1
    while depth:
        depth += (native[end] == '{') - (native[end] == '}')
        end += 1
    return native[start:end]


configuration = '\n'.join(block(marker) for marker in (
    'static int eagle_gallery_hex_digit(',
    'bool eagle_configure_island_live_gallery('
))

assert header.exists(), 'RED: native reader has no pinned, verified frame implementation'
assert 'eagle_island_read_verified_frame(directoryFD, index, expectedHashes[index - 1])' in native
assert 'eagle_configure_island_live_gallery(path, hashes)' in executor
assert 'frameSHA256' in custom and 'SHA256.hash(data: bytes)' in custom
assert 'prepareVerified' in package and 'EagleIslandGalleryPackage.prepareVerified(' in executor

with tempfile.TemporaryDirectory(prefix='eagle-island-readtime-') as scratch:
    path = Path(scratch)
    src = path / 'Check.m'
    exe = path / 'Check'
    first_png = path / 'first.png'
    other_png = path / 'other.png'
    first_png.write_bytes(png((255, 0, 0, 255)))
    other_png.write_bytes(png((0, 0, 255, 255)))
    src.write_text(r'''
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>
#include <CommonCrypto/CommonDigest.h>
#include "EagleIslandFrameReader.h"
static pthread_mutex_t eagle_island_live_lock = PTHREAD_MUTEX_INITIALIZER;
static char eagle_island_live_directory[4096] = {0};
static unsigned char eagle_island_live_hashes[17][CC_SHA256_DIGEST_LENGTH] = {{0}};
static bool eagle_island_live_configured = false;
''' + configuration + r'''
static void require(BOOL value, NSString *what) {
    if (!value) { NSLog(@"FAIL: %@", what); exit(1); }
}
int main(int argc, char **argv) { @autoreleasepool {
    NSString *root = [NSString stringWithUTF8String:argv[1]];
    NSString *frame = [root stringByAppendingPathComponent:@"frame01.png"];
    NSData *original = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];
    NSData *replacement = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[3]]];
    for (NSData *candidate in @[original, replacement]) {
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)candidate, NULL);
        CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
        require(image && CGImageGetWidth(image) == 1200 && CGImageGetHeight(image) == 500,
                @"both candidates are valid 1200x500 PNGs");
        if (image) CGImageRelease(image);
        if (source) CFRelease(source);
    }
    require([original writeToFile:frame atomically:YES], @"write original");
    unsigned char expected[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(original.bytes, (CC_LONG)original.length, expected);
    NSMutableString *digestHex = [NSMutableString new];
    for (int index = 0; index < CC_SHA256_DIGEST_LENGTH; index++)
        [digestHex appendFormat:@"%02x", expected[index]];
    NSMutableString *receipt = [NSMutableString new];
    for (int index = 0; index < 17; index++) [receipt appendString:digestHex];
    require(eagle_configure_island_live_gallery(root.fileSystemRepresentation, receipt.UTF8String),
            @"full receipt accepted by production configuration");
    require(eagle_island_live_configured &&
            memcmp(eagle_island_live_hashes[0], expected, sizeof(expected)) == 0,
            @"configured hash matches Swift receipt bytes");
    require(!eagle_configure_island_live_gallery(root.fileSystemRepresentation, "short") &&
            !eagle_island_live_configured, @"short receipt rejected and state cleared");
    NSString *uppercase = receipt.uppercaseString;
    require(!eagle_configure_island_live_gallery(root.fileSystemRepresentation, uppercase.UTF8String) &&
            !eagle_island_live_configured, @"uppercase receipt rejected and state cleared");
    require(!eagle_configure_island_live_gallery(root.fileSystemRepresentation, NULL) &&
            !eagle_island_live_configured, @"directory without receipt rejected");
    NSString *tooLong = [@"x" stringByPaddingToLength:4096 withString:@"x" startingAtIndex:0];
    require(!eagle_configure_island_live_gallery(tooLong.UTF8String, receipt.UTF8String) &&
            !eagle_island_live_configured, @"overlong directory rejected");
    require(eagle_configure_island_live_gallery(NULL, NULL) && !eagle_island_live_configured,
            @"transaction configuration clears safely");
    int directoryFD = open(root.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    require(directoryFD >= 0, @"open pinned directory");
    NSData *first = eagle_island_read_verified_frame(directoryFD, 1, expected);
    require([first isEqualToData:original], @"valid frame accepted");
    require([replacement writeToFile:frame atomically:YES], @"swap valid frame");
    require(eagle_island_read_verified_frame(directoryFD, 1, expected) == nil,
            @"valid 1200x500 replacement rejected at read time");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    require([NSFileManager.defaultManager createSymbolicLinkAtPath:frame
                                          withDestinationPath:@"outside.png" error:nil], @"symlink");
    require(eagle_island_read_verified_frame(directoryFD, 1, expected) == nil,
            @"symlink rejected");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    NSString *outside = [root stringByAppendingPathComponent:@"outside.png"];
    require([original writeToFile:outside atomically:YES], @"write outside");
    require(link(outside.fileSystemRepresentation, frame.fileSystemRepresentation) == 0, @"hardlink");
    require(eagle_island_read_verified_frame(directoryFD, 1, expected) == nil,
            @"multiply linked frame rejected");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    NSMutableData *oversized = [NSMutableData dataWithLength:2 * 1024 * 1024 + 1];
    require([oversized writeToFile:frame atomically:YES], @"write oversized");
    require(eagle_island_read_verified_frame(directoryFD, 1, expected) == nil,
            @"oversized frame rejected before allocation");
    close(directoryFD);
    NSLog(@"PASS: native point-of-use read accepts original; rejects valid replacement, symlink, hardlink and oversized frame");
    return 0;
} }
''')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-framework', 'Foundation',
                    '-framework', 'ImageIO',
                    '-I', str(header.parent), str(src), '-o', str(exe)], check=True)
    subprocess.run([str(exe), str(path), str(first_png), str(other_png)], check=True)
print('PASS: Swift/ObjC receipt frontier uses the same native point-of-use reader')
