import Foundation
import Darwin

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let source = root.appendingPathComponent("source", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)

        let large = source.appendingPathComponent("big.bin")
        _ = fm.createFile(atPath: large.path, contents: nil)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 128 * 1024 * 1024)
        try handle.close()
        try Data("café payload".utf8).write(to: source.appendingPathComponent("café.txt"))

        let output = root.appendingPathComponent("streamed.zip")
        try createZipArchive(fromDirectory: source, to: output, log: { _ in })
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        print("PEAK_RSS_BYTES \(usage.ru_maxrss)")

        let unsupported = root.appendingPathComponent("unsupported.zip")
        var rejected = false
        do {
            try createZipArchive(fromDirectory: source, to: unsupported,
                                 compressionMethod: 8, log: { _ in })
        } catch ZipError.corruptArchive { rejected = true }
        precondition(rejected && !fm.fileExists(atPath: unsupported.path))

        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: source)
        let nestedOutput = alias.appendingPathComponent("nested.zip")
        rejected = false
        do { try createZipArchive(fromDirectory: source, to: nestedOutput, log: { _ in }) }
        catch ZipError.corruptArchive { rejected = true }
        precondition(rejected && !fm.fileExists(atPath: nestedOutput.path))

        let oversized = source.appendingPathComponent("oversized.bin")
        _ = fm.createFile(atPath: oversized.path, contents: nil)
        let hugeHandle = try FileHandle(forWritingTo: oversized)
        try hugeHandle.truncate(atOffset: UInt64(UInt32.max))
        try hugeHandle.close()
        rejected = false
        do { try createZipArchive(fromDirectory: source, to: unsupported, log: { _ in }) }
        catch ZipError.corruptArchive { rejected = true }
        precondition(rejected && !fm.fileExists(atPath: unsupported.path))

        let entries = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        precondition(!entries.contains { $0.lastPathComponent.hasPrefix(".EagleZIP-") })
        print("PASS: streaming writer rejects deflate, aliased output and ZIP32 overflow")
    }
}
