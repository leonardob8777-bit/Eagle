import Darwin
import Foundation

private func theme(_ frames: Int) -> EagleDockGalleryTheme {
    EagleDockGalleryTheme(
        id: "fixture", version: 3, title: "Fixture", titleES: "Ejemplo",
        subtitle: "Cache", subtitleES: "Caché", accent: "#123456",
        previewURL: URL(string: "https://example.invalid/preview")!, animatedPreviewURL: nil,
        packageURL: URL(string: "https://example.invalid/package")!, sha256: "unused",
        byteCount: 1, frameCount: frames, fps: frames == 17 ? 6 : 1,
        width: 1146, height: 318
    )
}

private let header = Data([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
    0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x04, 0x7a, 0x00, 0x00, 0x01, 0x3e,
])

private func frame(_ marker: UInt8 = 7) -> Data {
    header + Data([marker])
}

private func url(_ directory: URL, _ index: Int = 1) -> URL {
    directory.appendingPathComponent(String(format: "frame%02d.png", index))
}

@MainActor
private func check(_ directory: URL, count: Int = 1, validate: EagleDockGalleryCachedFrames.ValidateFrame) -> Bool {
    EagleDockGalleryCachedFrames.areValid(in: directory, theme: theme(count), validateFrame: validate)
}

@main
private enum DockCacheFDFixture {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let manager = FileManager.default
        let single = root.appendingPathComponent("single", isDirectory: true)
        try manager.createDirectory(at: single, withIntermediateDirectories: true)
        try frame().write(to: url(single))
        var validated = 0
        let validate: EagleDockGalleryCachedFrames.ValidateFrame = { data, _ in
            validated += 1
            return data.starts(with: header)
        }
        precondition(check(single, validate: validate) && validated == 1, "regular frame rejected")

        let motion = root.appendingPathComponent("motion", isDirectory: true)
        try manager.createDirectory(at: motion, withIntermediateDirectories: true)
        for index in 1...17 { try frame(UInt8(index)).write(to: url(motion, index)) }
        validated = 0
        precondition(check(motion, count: 17, validate: validate) && validated == 17,
                     "seventeen regular frames rejected")

        let outside = root.appendingPathComponent("outside.png")
        try frame().write(to: outside)
        try manager.removeItem(at: url(single))
        try manager.createSymbolicLink(at: url(single), withDestinationURL: outside)
        validated = 0
        precondition(!check(single, validate: validate) && validated == 0,
                     "symlink frame reached validation")

        try manager.removeItem(at: url(single))
        precondition(mkfifo(url(single).path, 0o600) == 0)
        validated = 0
        precondition(!check(single, validate: validate) && validated == 0,
                     "FIFO frame reached validation")

        try manager.removeItem(at: url(single))
        try manager.createDirectory(at: url(single), withIntermediateDirectories: false)
        validated = 0
        precondition(!check(single, validate: validate) && validated == 0,
                     "directory frame reached validation")

        try manager.removeItem(at: url(single))
        let oversized = url(single)
        let oversizedFD = Darwin.open(oversized.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        precondition(oversizedFD >= 0)
        precondition(ftruncate(oversizedFD, 16 * 1024 * 1024 + 1) == 0)
        _ = Darwin.close(oversizedFD)
        validated = 0
        precondition(!check(single, validate: validate) && validated == 0,
                     "oversized frame reached validation")
        let exactFrameFD = Darwin.open(oversized.path, O_WRONLY)
        precondition(exactFrameFD >= 0)
        precondition(ftruncate(exactFrameFD, 16 * 1024 * 1024) == 0)
        let exactFrameHeader = header.withUnsafeBytes { bytes in
            Darwin.pwrite(exactFrameFD, bytes.baseAddress, bytes.count, 0)
        }
        precondition(exactFrameHeader == header.count)
        _ = Darwin.close(exactFrameFD)
        validated = 0
        precondition(check(single, validate: validate) && validated == 1,
                     "exactly 16 MiB frame was rejected")

        let aggregate = root.appendingPathComponent("aggregate", isDirectory: true)
        try manager.createDirectory(at: aggregate, withIntermediateDirectories: true)
        for index in 1...17 {
            let fd = Darwin.open(url(aggregate, index).path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            precondition(fd >= 0)
            let length = 4 * 1024 * 1024 + (index == 17 ? 1 : 0)
            precondition(ftruncate(fd, off_t(length)) == 0)
            let written = header.withUnsafeBytes { bytes in
                Darwin.pwrite(fd, bytes.baseAddress, bytes.count, 0)
            }
            precondition(written == header.count)
            _ = Darwin.close(fd)
        }
        validated = 0
        precondition(!check(aggregate, count: 17, validate: validate) && validated == 16,
                     "aggregate over 64 MiB reached final frame validation")
        for index in 1...17 {
            let fd = Darwin.open(url(aggregate, index).path, O_WRONLY)
            precondition(fd >= 0)
            let length = index == 17 ? 32 : 4 * 1024 * 1024 - 2
            precondition(ftruncate(fd, off_t(length)) == 0)
            _ = Darwin.close(fd)
        }
        validated = 0
        precondition(check(aggregate, count: 17, validate: validate) && validated == 17,
                     "exactly 64 MiB aggregate was rejected")

        try manager.removeItem(at: url(single))
        try manager.linkItem(at: outside, to: url(single))
        validated = 0
        precondition(!check(single, validate: validate) && validated == 0,
                     "multiply linked frame reached validation")

        let directoryLink = root.appendingPathComponent("directory-link", isDirectory: true)
        try manager.createSymbolicLink(at: directoryLink, withDestinationURL: motion)
        validated = 0
        precondition(!check(directoryLink, count: 17, validate: validate) && validated == 0,
                     "symlink directory reached validation")

        let swapped = root.appendingPathComponent("swapped", isDirectory: true)
        let old = root.appendingPathComponent("old", isDirectory: true)
        try manager.createDirectory(at: swapped, withIntermediateDirectories: true)
        for index in 1...17 { try frame(UInt8(index)).write(to: url(swapped, index)) }
        var swappedOnce = false
        let swapDuringValidation: EagleDockGalleryCachedFrames.ValidateFrame = { data, _ in
            if !swappedOnce {
                swappedOnce = true
                try! manager.moveItem(at: swapped, to: old)
                try! manager.createDirectory(at: swapped, withIntermediateDirectories: true)
                for index in 1...17 { try! frame(UInt8(index + 20)).write(to: url(swapped, index)) }
            }
            return data.starts(with: header)
        }
        precondition(!check(swapped, count: 17, validate: swapDuringValidation),
                     "cache accepted a directory replaced during validation")

        print("PASS: Dock cache FD reader accepts 1/17 regular frames and exact 16/64 MiB boundaries; rejects symlink, FIFO, directory, hardlink, over-limit frame/aggregate, directory symlink and directory swap")
    }
}
