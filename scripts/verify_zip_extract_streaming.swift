import Darwin
import Foundation

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let largeURL = root.appendingPathComponent("large.zip")
        let large = try ZipArchive(data: Data(contentsOf: largeURL), log: { _ in })
        guard let entry = large["large.bin"] else { fatalError("Missing large entry") }
        let destination = root.appendingPathComponent("expanded.bin")
        try large.extract(entry, to: destination)
        var afterExtract = rusage()
        precondition(getrusage(RUSAGE_SELF, &afterExtract) == 0)
        print("AFTER_EXTRACT_RSS_BYTES \(afterExtract.ru_maxrss)")
        let modeReference = root.appendingPathComponent("mode-reference")
        try Data("reference".utf8).write(to: modeReference, options: .atomic)
        let permissions = try FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions] as? NSNumber
        let expectedPermissions = try FileManager.default.attributesOfItem(atPath: modeReference.path)[.posixPermissions] as? NSNumber
        precondition(permissions == expectedPermissions)
        let size = try FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber
        precondition(size?.uint64Value == 128 * 1024 * 1024)
        let handle = try FileHandle(forReadingFrom: destination)
        let first = try handle.read(upToCount: 1024 * 1024)
        try handle.seek(toOffset: 127 * 1024 * 1024)
        let last = try handle.read(upToCount: 1024 * 1024)
        try handle.close()
        precondition(first?.count == 1024 * 1024 && first?.allSatisfy { $0 == 0 } == true)
        precondition(last?.count == 1024 * 1024 && last?.allSatisfy { $0 == 0 } == true)

        let stored = try ZipArchive(
            data: Data(contentsOf: root.appendingPathComponent("stored.zip")), log: { _ in }
        )
        guard let small = stored["hello.txt"] else { fatalError("Missing stored entry") }
        let smallOutput = root.appendingPathComponent("hello.txt")
        try stored.extract(small, to: smallOutput)
        let smallBytes = try Data(contentsOf: smallOutput)
        precondition(smallBytes == Data("hello".utf8))
        let rootFD = root.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        precondition(rootFD >= 0)
        defer { _ = Darwin.close(rootFD) }
        let pinnedOutput = root.appendingPathComponent("pinned-hello.txt")
        try stored.extract(small, to: pinnedOutput, parentFD: rootFD)
        let pinnedBytes = try Data(contentsOf: pinnedOutput)
        precondition(pinnedBytes == Data("hello".utf8))

        let broken = try ZipArchive(
            data: Data(contentsOf: root.appendingPathComponent("broken.zip")), log: { _ in }
        )
        guard let brokenEntry = broken["large.bin"] else { fatalError("Missing broken entry") }
        let unchanged = root.appendingPathComponent("unchanged.bin")
        try Data("previous".utf8).write(to: unchanged)
        var rejected = false
        do { try broken.extract(brokenEntry, to: unchanged) }
        catch { rejected = true }
        precondition(rejected)
        let unchangedBytes = try Data(contentsOf: unchanged)
        precondition(unchangedBytes == Data("previous".utf8))
        let pinnedUnchanged = root.appendingPathComponent("pinned-unchanged.bin")
        try Data("previous".utf8).write(to: pinnedUnchanged)
        var pinnedRejected = false
        do { try broken.extract(brokenEntry, to: pinnedUnchanged, parentFD: rootFD) }
        catch { pinnedRejected = true }
        precondition(pinnedRejected)
        let pinnedUnchangedBytes = try Data(contentsOf: pinnedUnchanged)
        precondition(pinnedUnchangedBytes == Data("previous".utf8))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        precondition(!names.contains { $0.hasPrefix(".EagleUnzip-") })

        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        print("PEAK_RSS_BYTES \(usage.ru_maxrss)")
        print("PASS: stored and deflated entries stream to atomic files; corrupt input preserves destination")
    }
}
