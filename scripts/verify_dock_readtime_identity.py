#!/usr/bin/env python3
"""Exercise the real Dock receipt and shared native reader across a frame swap."""
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
executor = (repo / app_source_path('EagleAdapters/Access/EagleDockGalleryExecutor.swift')).read_text()
native = (repo / app_source_path('kexploit/pe/rc.m')).read_text()
receipt = repo / app_source_path('EagleAdapters/DockGallery/EagleDockGalleryFrameReceipt.swift')
header = (repo / app_source_path('kexploit/pe/EagleIslandFrameReader.h')).read_text()
frame_image = (repo / app_source_path('EagleAdapters/DockGallery/EagleDockGalleryFrameImage.swift')).read_text()

assert receipt.exists(), 'RED: Dock has no bounded frame receipt'
assert 'eagle_read_verified_gallery_frame(' in header, 'RED: no shared native FD/hash reader'
assert 'eagle_read_verified_gallery_frame(' in native, 'RED: Dock still decodes by pathname'
assert 'EagleDockGalleryFrameReceipt.prepare(' in executor, 'RED: Apply lacks a frame receipt'
assert 'UIImage imageWithContentsOfFile' not in native[native.index('static bool eagle_install_dock_gallery_texture('):
                                                        native.index('static bool eagle_prepare_island_fallback_view(')]
assert 'O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC' in header
for method in ('static func validate(', 'static func isValid('):
    body = frame_image[frame_image.index(method):]
    assert body.index('EagleDockGalleryPNGHeader.matches(data, width: theme.width, height: theme.height)') < body.index('UIImage(data: data)')


def png(color, width=1146, height=318):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    raw = ((b'\0' + bytes(color) * width) * height
           if width * height <= 1146 * 318 else b'\0')
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


with tempfile.TemporaryDirectory(prefix='eagle-dock-readtime-') as scratch:
    root = Path(scratch)
    frames = root / 'frames'
    frames.mkdir()
    original = png((255, 0, 0, 255))
    replacement = png((0, 0, 255, 255))
    huge_header = png((255, 0, 0, 255), width=250_000, height=250_000)
    too_many_pixels = png((255, 0, 0, 255), width=4096, height=2048)
    tiny = png((255, 0, 0, 255), width=1, height=1)
    (frames / 'frame01.png').write_bytes(original)
    (root / 'replacement.png').write_bytes(replacement)
    (root / 'huge.png').write_bytes(huge_header)
    (root / 'too-many-pixels.png').write_bytes(too_many_pixels)
    (root / 'tiny.png').write_bytes(tiny)
    swift = root / 'Check.swift'
    swift.write_text(r'''
import Darwin
import Foundation

@main enum Check {
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let frame = directory.appendingPathComponent("frame01.png")
        let replacement = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let receipt = try EagleDockGalleryFrameReceipt.prepare(directory: directory, frameCount: 1)
        precondition(receipt.frameSHA256.count == 1 && receipt.digestString.utf8.count == 64)
        let firstBytes = try Data(contentsOf: frame)
        precondition(EagleDockGalleryPNGHeader.matches(firstBytes, width: 1146, height: 318))
        let tiny = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[4]))
        precondition(EagleDockGalleryPNGHeader.matches(tiny, width: 1, height: 1))
        precondition(!EagleDockGalleryPNGHeader.matches(tiny, width: 1146, height: 318))
        let tooManyPixels = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[5]))
        precondition(!EagleDockGalleryPNGHeader.matches(tooManyPixels, width: 4096, height: 2048))
        var tooManyBytes = firstBytes
        tooManyBytes.append(contentsOf: repeatElement(0, count: 16 * 1024 * 1024))
        precondition(!EagleDockGalleryPNGHeader.matches(tooManyBytes, width: 1146, height: 318))
        try replacement.write(to: frame, options: .atomic)
        do {
            _ = try EagleDockGalleryFrameReceipt.prepare(
                directory: directory, frameCount: 1, expectedSHA256: receipt.frameSHA256
            )
            preconditionFailure("Swapped valid PNG matched the original receipt")
        } catch { }
        let current = try EagleDockGalleryFrameReceipt.prepare(directory: directory, frameCount: 1)
        precondition(current.frameSHA256 != receipt.frameSHA256)
        for index in 2...17 {
            try replacement.write(to: directory.appendingPathComponent(String(format: "frame%02d.png", index)))
        }
        let motion = try EagleDockGalleryFrameReceipt.prepare(directory: directory, frameCount: 17)
        precondition(motion.frameSHA256.count == 17 && motion.digestString.utf8.count == 17 * 64)
        precondition(motion.frameSHA256.allSatisfy { $0 == current.frameSHA256[0] })
        let cancelled = Task.detached { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try EagleDockGalleryFrameReceipt.prepare(directory: directory, frameCount: 17)
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        let cancelledResult = await cancelled.value
        precondition(cancelledResult, "Cancelled receipt continued toward Apply")
        let huge = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))
        precondition(!EagleDockGalleryPNGHeader.matches(huge, width: 1146, height: 318))
        try huge.write(to: frame, options: .atomic)
        do {
            _ = try EagleDockGalleryFrameReceipt.prepare(directory: directory, frameCount: 1)
            preconditionFailure("Huge IHDR reached the decoder")
        } catch { }
        try FileManager.default.removeItem(at: frame)
        precondition(mkfifo(frame.path, 0o600) == 0)
        do {
            _ = try EagleDockGalleryFrameReceipt.prepare(directory: directory, frameCount: 1)
            preconditionFailure("FIFO was accepted")
        } catch { }
        print("PASS: Dock receipt binds 1/17 decoded PNG frames to pinned bytes and rejects a valid swap")
    }
}
''')
    swift_binary = root / 'CheckSwift'
    subprocess.run(['swiftc', '-swift-version', '6', '-parse-as-library', str(receipt), str(swift),
                    '-o', str(swift_binary)], check=True, timeout=60)
    subprocess.run([str(swift_binary), str(frames), str(root / 'replacement.png'),
                    str(root / 'huge.png'), str(root / 'tiny.png'),
                    str(root / 'too-many-pixels.png')], check=True, timeout=20)
    (frames / 'frame01.png').unlink()
    (frames / 'frame01.png').write_bytes(original)

    config = '\n'.join(declaration(native, marker) for marker in (
        'static int eagle_gallery_hex_digit(', 'bool eagle_configure_remote_dock_gallery('
    ))
    objc = root / 'Check.m'
    objc.write_text(r'''
#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <sys/stat.h>
#include <unistd.h>
#include "EagleIslandFrameReader.h"
static pthread_mutex_t eagle_remote_dock_lock = PTHREAD_MUTEX_INITIALIZER;
static char eagle_remote_dock_directory[4096] = {0};
static int eagle_remote_dock_frame_count = 0;
static double eagle_remote_dock_duration = 0.0;
static unsigned char eagle_remote_dock_hashes[17][CC_SHA256_DIGEST_LENGTH] = {{0}};
static bool eagle_remote_dock_configured = false;
''' + config + r'''
static void require(BOOL value, NSString *what) {
    if (!value) { NSLog(@"FAIL: %@", what); exit(1); }
}
int main(int argc, char **argv) { @autoreleasepool {
    NSString *directory = [NSString stringWithUTF8String:argv[1]];
    NSString *frame = [directory stringByAppendingPathComponent:@"frame01.png"];
    NSData *first = [NSData dataWithContentsOfFile:frame];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(first.bytes, (CC_LONG)first.length, digest);
    NSMutableString *hex = [NSMutableString new];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    require(eagle_configure_remote_dock_gallery(directory.fileSystemRepresentation, 1, 1, hex.UTF8String),
            @"valid one-frame receipt accepted");
    require(eagle_remote_dock_configured && eagle_remote_dock_frame_count == 1 &&
            memcmp(eagle_remote_dock_hashes[0], digest, sizeof(digest)) == 0,
            @"native configured exact digest");
    NSMutableString *motionReceipt = [NSMutableString new];
    for (int i = 0; i < 17; i++) [motionReceipt appendString:hex];
    require(eagle_configure_remote_dock_gallery(directory.fileSystemRepresentation, 17, 2.833333,
                                                 motionReceipt.UTF8String) &&
            eagle_remote_dock_frame_count == 17 &&
            memcmp(eagle_remote_dock_hashes[16], digest, sizeof(digest)) == 0,
            @"full 17-frame receipt accepted");
    require(!eagle_configure_remote_dock_gallery(directory.fileSystemRepresentation, 1, 1, "bad") &&
            !eagle_remote_dock_configured, @"short receipt rejected and cleared");
    require(eagle_configure_remote_dock_gallery(NULL, 0, 0, NULL) && !eagle_remote_dock_configured,
            @"restore clears remote state");
    int directoryFD = open(directory.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    require(directoryFD >= 0, @"open directory");
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) != nil,
            @"original frame accepted");
    NSData *other = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];
    require([other writeToFile:frame atomically:YES], @"swap valid frame");
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) == nil,
            @"valid PNG replacement rejected");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    require([NSFileManager.defaultManager createSymbolicLinkAtPath:frame withDestinationPath:@"outside.png" error:nil],
            @"create symlink");
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) == nil,
            @"symlink rejected");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    NSString *outside = [directory stringByAppendingPathComponent:@"outside.png"];
    require([first writeToFile:outside atomically:YES], @"write outside");
    require(link(outside.fileSystemRepresentation, frame.fileSystemRepresentation) == 0, @"hardlink");
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) == nil,
            @"hardlink rejected");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    require(mkfifo(frame.fileSystemRepresentation, 0600) == 0, @"FIFO");
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) == nil,
            @"FIFO rejected without blocking");
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    int huge = open(frame.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    require(huge >= 0 && ftruncate(huge, 16 * 1024 * 1024 + 1) == 0, @"oversized frame");
    close(huge);
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) == nil,
            @"oversized frame rejected before allocation");
    NSData *hugeHeader = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[3]]];
    [NSFileManager.defaultManager removeItemAtPath:frame error:nil];
    require([hugeHeader writeToFile:frame atomically:YES], @"huge IHDR");
    CC_SHA256(hugeHeader.bytes, (CC_LONG)hugeHeader.length, digest);
    require(eagle_read_verified_gallery_frame(directoryFD, 1, digest, 16 * 1024 * 1024, 1146, 318) == nil,
            @"huge IHDR rejected before UIImage");
    close(directoryFD);
    NSLog(@"PASS: native Dock reader rejects valid swap, link, FIFO and oversized frame");
    return 0;
} }
''')
    objc_binary = root / 'CheckNative'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-framework', 'Foundation',
                    '-I', str((repo / app_source_path('kexploit/pe/EagleIslandFrameReader.h')).parent),
                    str(objc), '-o', str(objc_binary)], check=True, timeout=60)
    subprocess.run([str(objc_binary), str(frames), str(root / 'replacement.png'),
                    str(root / 'huge.png')], check=True, timeout=5)
print('PASS: Dock Apply uses bounded receipt and native point-of-use reader; built-in decoder stays separate')
