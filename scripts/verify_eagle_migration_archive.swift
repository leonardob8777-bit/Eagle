import CryptoKit
import Darwin
import Foundation

@main
enum MigrationArchiveChecks {
    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.count == 4, arguments[1] == "extract" {
            do {
                _ = try EagleMigrationArchive.extract(
                    from: URL(fileURLWithPath: arguments[2]), to: URL(fileURLWithPath: arguments[3])
                )
            } catch {
                print("REJECTED: \(type(of: error))")
                exit(23)
            }
            return
        }
        if arguments.count == 4, arguments[1] == "repack" {
            try createZipArchive(
                fromDirectory: URL(fileURLWithPath: arguments[2]),
                to: URL(fileURLWithPath: arguments[3]), log: { _ in }
            )
            return
        }
        if arguments.count == 4, arguments[1] == "write" {
            do {
                _ = try EagleMigrationArchive.write(
                    snapshot: URL(fileURLWithPath: arguments[2]),
                    sourceIdentifier: "app.eagle.personalization", sourceHome: "/new/home",
                    to: URL(fileURLWithPath: arguments[3])
                )
            } catch {
                print("REJECTED: \(type(of: error))")
                exit(23)
            }
            return
        }
        let root = URL(fileURLWithPath: arguments[1])
        let size = Int64(arguments[2])!
        let snapshot = root.appendingPathComponent("Snapshot", isDirectory: true)
        let fm = FileManager.default
        for name in ["Documents/.DO-NOT-DELETE-eagle", "Library/Application Support/Empty", "Library/Caches"] {
            try fm.createDirectory(at: snapshot.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let preferences = try PropertyListSerialization.data(
            fromPropertyList: ["favoriteIDs": ["saved-1"], "appearance": "dark"], format: .binary, options: 0
        )
        try preferences.write(to: snapshot.appendingPathComponent("Preferences.plist"))
        let empty = snapshot.appendingPathComponent("Library/Caches/empty")
        fm.createFile(atPath: empty.path, contents: Data())
        let hidden = snapshot.appendingPathComponent("Documents/.DO-NOT-DELETE-eagle/.original")
        try Data("saved original".utf8).write(to: hidden)
        try Data("plain".utf8).write(to: snapshot.appendingPathComponent("Documents/cafe.txt"))
        try Data("accented".utf8).write(to: snapshot.appendingPathComponent("Documents/café.txt"))
        let big = snapshot.appendingPathComponent("Documents/movie.bin")
        let fd = Darwin.open(big.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600))
        precondition(fd >= 0 && Darwin.ftruncate(fd, size) == 0 && Darwin.close(fd) == 0)
        let package = root.appendingPathComponent("Transfer.eaglemigration")
        let manifest = try EagleMigrationArchive.write(
            snapshot: snapshot, sourceIdentifier: "com.leonardobaptiste.laracustom",
            sourceHome: "/private/var/mobile/Containers/Data/Application/OLD", to: package
        )
        var afterWrite = rusage()
        precondition(getrusage(RUSAGE_SELF, &afterWrite) == 0)
        print("AFTER_WRITE_RSS_BYTES \(afterWrite.ru_maxrss)")
        precondition(manifest.files.count == 6)
        precondition(manifest.directories.contains("Library/Application Support/Empty"))
        let movie = manifest.files.first(where: { $0.path == "Documents/movie.bin" })!
        precondition(movie.size == size)
        precondition(movie.chunks.count == Int((size + 64 * 1_024 * 1_024 - 1) / (64 * 1_024 * 1_024)))
        let restored = root.appendingPathComponent("Restored")
        let extracted = try EagleMigrationArchive.extract(from: package, to: restored)
        var afterExtract = rusage()
        precondition(getrusage(RUSAGE_SELF, &afterExtract) == 0)
        print("AFTER_EXTRACT_RSS_BYTES \(afterExtract.ru_maxrss)")
        precondition(manifest == extracted)
        let hiddenBytes = try Data(contentsOf: restored.appendingPathComponent("Documents/.DO-NOT-DELETE-eagle/.original"))
        precondition(hiddenBytes == Data("saved original".utf8))
        let restoredPreferences = try Data(contentsOf: restored.appendingPathComponent("Preferences.plist"))
        precondition(restoredPreferences == preferences)
        let plain = try Data(contentsOf: restored.appendingPathComponent("Documents/cafe.txt"))
        let accented = try Data(contentsOf: restored.appendingPathComponent("Documents/café.txt"))
        precondition(plain == Data("plain".utf8) && accented == Data("accented".utf8))
        let savedSize = try fm.attributesOfItem(atPath: restored.appendingPathComponent("Documents/movie.bin").path)[.size] as! NSNumber
        precondition(savedSize.int64Value == size)
        let emptySize = try fm.attributesOfItem(atPath: restored.appendingPathComponent("Library/Caches/empty").path)[.size] as! NSNumber
        precondition(emptySize.intValue == 0)

        func rejected(_ operation: () throws -> Void) {
            do { try operation(); preconditionFailure("Invalid migration unexpectedly accepted") } catch { }
        }
        rejected { _ = try EagleMigrationArchive.extract(from: package, to: restored) }
        rejected {
            _ = try EagleMigrationArchive.write(
                snapshot: snapshot, sourceIdentifier: "app.eagle.personalization", sourceHome: "/new/home", to: package
            )
        }
        precondition(fm.fileExists(atPath: package.path))
        let link = snapshot.appendingPathComponent("Documents/link")
        try fm.createSymbolicLink(at: link, withDestinationURL: hidden)
        rejected {
            _ = try EagleMigrationArchive.write(
                snapshot: snapshot, sourceIdentifier: "app.eagle.personalization", sourceHome: "/new/home",
                to: root.appendingPathComponent("symlink.eaglemigration")
            )
        }
        try fm.removeItem(at: link)
        let hardlink = snapshot.appendingPathComponent("Documents/hardlink")
        try fm.linkItem(at: hidden, to: hardlink)
        rejected {
            _ = try EagleMigrationArchive.write(
                snapshot: snapshot, sourceIdentifier: "app.eagle.personalization", sourceHome: "/new/home",
                to: root.appendingPathComponent("hardlink.eaglemigration")
            )
        }
        try fm.removeItem(at: hardlink)
        let gate = AsyncStream<Void> { _ in }
        let cancelledPackage = root.appendingPathComponent("cancelled.eaglemigration")
        let task = Task.detached {
            for await _ in gate { }
            return try EagleMigrationArchive.write(
                snapshot: snapshot, sourceIdentifier: "app.eagle.personalization", sourceHome: "/new/home",
                to: cancelledPackage
            )
        }
        task.cancel()
        do {
            _ = try await task.value
            preconditionFailure("Cancelled export unexpectedly succeeded")
        } catch is CancellationError { }
        precondition(!fm.fileExists(atPath: cancelledPackage.path))
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        print("PEAK_RSS_BYTES \(usage.ru_maxrss)")
        print("PASS: roundtrip \(size) bytes, opaque chunks, hidden originals, empty files/directories and existing destination preservation")
    }
}
