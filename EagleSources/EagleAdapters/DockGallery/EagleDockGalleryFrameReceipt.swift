import CryptoKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO

/// Cheap PNG geometry gate before ImageIO sees cached or imported Dock bytes.
/// Full PNG validation still belongs to the decoder.
nonisolated enum EagleDockGalleryPNGHeader {
    static let maximumBytes = 16 * 1024 * 1024
    static let maximumPixels = 4 * 1024 * 1024

    static func matches(_ data: Data, width: Int, height: Int) -> Bool {
        guard data.count >= 33, data.count <= maximumBytes,
              width > 0, height > 0, width <= 4096, height <= 4096,
              height <= maximumPixels / width else { return false }
        // Signature, first IHDR chunk (13 bytes), and the caller's dimensions.
        return data.starts(with: [
            0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
            0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
            UInt8((width >> 24) & 0xff), UInt8((width >> 16) & 0xff),
            UInt8((width >> 8) & 0xff), UInt8(width & 0xff),
            UInt8((height >> 24) & 0xff), UInt8((height >> 16) & 0xff),
            UInt8((height >> 8) & 0xff), UInt8(height & 0xff),
        ])
    }
}

/// Binds the bytes checked for one Dock Apply to the native frame reader.
/// A remote cached package is validated again at Apply; this receipt does not
/// prove that an older cache still matches its downloaded ZIP checksum.
nonisolated struct EagleDockGalleryFrameReceipt: Sendable {
    static let maximumFrameBytes = EagleDockGalleryPNGHeader.maximumBytes
    static let maximumTotalBytes = 64 * 1024 * 1024

    let directory: URL
    let frameCount: Int
    let frameSHA256: [String]

    var digestString: String {
        frameSHA256.joined()
    }

    static func prepare(
        directory: URL, frameCount: Int, expectedSHA256: [String]? = nil
    ) throws -> Self {
        try Task.checkCancellation()
        guard frameCount == 1 || frameCount == 17,
              expectedSHA256 == nil || expectedSHA256?.count == frameCount else {
            throw URLError(.cannotDecodeContentData)
        }
        let directoryFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryFD >= 0 else { throw URLError(.cannotOpenFile) }
        defer { _ = Darwin.close(directoryFD) }
        var directoryInfo = stat()
        guard fstat(directoryFD, &directoryInfo) == 0,
              directoryInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw URLError(.cannotOpenFile)
        }

        var total = 0
        var hashes: [String] = []
        hashes.reserveCapacity(frameCount)
        for index in 1...frameCount {
            try Task.checkCancellation()
            let name = String(format: "frame%02d.png", index)
            let frameFD = name.withCString {
                openat(directoryFD, $0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            }
            guard frameFD >= 0 else { throw URLError(.cannotOpenFile) }
            let data: Data
            do {
                defer { _ = Darwin.close(frameFD) }
                var info = stat()
                guard fstat(frameFD, &info) == 0,
                      info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                      info.st_nlink == 1,
                      info.st_size > 0,
                      info.st_size <= Self.maximumFrameBytes,
                      total <= Self.maximumTotalBytes - Int(info.st_size) else {
                    throw URLError(.cannotDecodeContentData)
                }
                var bytes = Data(capacity: Int(info.st_size))
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                while bytes.count < Int(info.st_size) {
                    try Task.checkCancellation()
                    let remaining = min(buffer.count, Int(info.st_size) - bytes.count)
                    let amount = buffer.withUnsafeMutableBytes { raw in
                        Darwin.read(frameFD, raw.baseAddress, remaining)
                    }
                    if amount < 0 && errno == EINTR { continue }
                    guard amount > 0 else { throw URLError(.cannotDecodeContentData) }
                    bytes.append(contentsOf: buffer.prefix(amount))
                }
                var finalInfo = stat()
                guard fstat(frameFD, &finalInfo) == 0,
                      finalInfo.st_dev == info.st_dev,
                      finalInfo.st_ino == info.st_ino,
                      finalInfo.st_size == info.st_size,
                      finalInfo.st_nlink == 1 else {
                    throw URLError(.cannotDecodeContentData)
                }
                var finalByte: UInt8 = 0
                var beyond: Int
                repeat { beyond = Darwin.read(frameFD, &finalByte, 1) }
                while beyond < 0 && errno == EINTR
                guard beyond == 0 else { throw URLError(.cannotDecodeContentData) }
                data = bytes
            }
            guard EagleDockGalleryPNGHeader.matches(data, width: 1146, height: 318) else {
                throw URLError(.cannotDecodeContentData)
            }
            // Verify the exact bytes from the pinned descriptor, after the
            // cheap IHDR gate and before treating them as an Apply receipt.
            guard let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
            ), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                image.width == 1146, image.height == 318 else {
                throw URLError(.cannotDecodeContentData)
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if let expectedSHA256,
               digest != expectedSHA256[index - 1] {
                throw URLError(.cannotDecodeContentData)
            }
            total += data.count
            hashes.append(digest)
        }
        return Self(directory: directory, frameCount: frameCount, frameSHA256: hashes)
    }
}
