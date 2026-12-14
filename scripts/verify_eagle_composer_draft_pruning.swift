import Darwin
import Foundation

@main
enum ComposerDraftChecks {
    static func owned(_ root: URL, ext: String) -> URL {
        root.appendingPathComponent(
            "EagleMatch-\(UUID().uuidString)-\(UUID().uuidString).\(ext)"
        )
    }

    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(
            "eagle-composer-prune-check-\(UUID().uuidString)", isDirectory: true
        )
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }

        let root = base.appendingPathComponent("drafts", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let source = root.appendingPathComponent("selected.mov")
        try Data([1, 2, 3]).write(to: source)
        let oldMovie = owned(root, ext: "mov")
        let oldPhoto = owned(root, ext: "img")
        let legacy = root.appendingPathComponent("EagleMatch-\(UUID().uuidString).mov")
        let user = root.appendingPathComponent("my-movie.mov")
        for file in [oldMovie, oldPhoto, legacy, user] {
            try Data([4]).write(to: file)
        }
        let victim = base.appendingPathComponent("victim.mov")
        try Data([5]).write(to: victim)
        let linked = owned(root, ext: "mov")
        try fm.createSymbolicLink(at: linked, withDestinationURL: victim)
        let hardlinked = owned(root, ext: "img")
        precondition(Darwin.link(victim.path, hardlinked.path) == 0)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: false)
        let nestedOld = owned(nested, ext: "mov")
        try Data([6]).write(to: nestedOld)

        let first = EagleComposerDrafts.pruneOrphans(
            in: root, preserving: source, maximumScannedEntries: 1_000,
            maximumRemovals: 1_000
        )
        precondition(first.removed == 2 && first.scanned >= 8)
        precondition(!fm.fileExists(atPath: oldMovie.path) && !fm.fileExists(atPath: oldPhoto.path))
        for file in [source, legacy, user, linked, hardlinked, nestedOld, victim] {
            precondition(fm.fileExists(atPath: file.path), "Removed a file outside the Composer draft set")
        }

        // The same-session copy survives another import and leaves through
        // its lease, while a prior-session orphan is removed by that import.
        var active: EagleComposerMovie? = try EagleComposerMovie.importedCopy(from: source, in: root)
        let activePath = active!.url
        let interrupted = owned(root, ext: "img")
        try Data([9]).write(to: interrupted)
        do {
            let photo = try EagleComposerPhoto.importedCopy(from: source, in: root)
            precondition(fm.fileExists(atPath: activePath.path))
            precondition(!fm.fileExists(atPath: interrupted.path))
            precondition(photo.url.pathExtension == "img")
        }
        precondition(fm.fileExists(atPath: activePath.path))
        active = nil
        precondition(!fm.fileExists(atPath: activePath.path))

        // A picker can return an old-looking path within the same directory.
        let selectedOld = owned(root, ext: "mov")
        try Data([7, 8]).write(to: selectedOld)
        do {
            let imported = try EagleComposerMovie.importedCopy(from: selectedOld, in: root)
            let selectedCopy = try Data(contentsOf: imported.url)
            precondition(selectedCopy == Data([7, 8]))
            precondition(fm.fileExists(atPath: selectedOld.path))
        }

        let batch = base.appendingPathComponent("batch", isDirectory: true)
        try fm.createDirectory(at: batch, withIntermediateDirectories: false)
        for _ in 0..<24 { try Data([1]).write(to: owned(batch, ext: "mov")) }
        let small = EagleComposerDrafts.pruneOrphans(
            in: batch, preserving: source,
            maximumScannedEntries: 3, maximumRemovals: 100
        )
        precondition(small.scanned == 3 && small.removed == 3)
        let limited = EagleComposerDrafts.pruneOrphans(in: batch, preserving: source)
        precondition(limited.removed == 8 && limited.scanned <= 256)
        let batchNames = try fm.contentsOfDirectory(atPath: batch.path)
        precondition(batchNames.count == 13)

        let crowded = base.appendingPathComponent("crowded", isDirectory: true)
        try fm.createDirectory(at: crowded, withIntermediateDirectories: false)
        let stale = (0..<24).map { _ in owned(crowded, ext: "img") }
        for file in stale { try Data([1]).write(to: file) }
        let distractors = (0..<340).map { crowded.appendingPathComponent("other-\($0).mov") }
        for file in distractors { try Data([2]).write(to: file) }
        let crowdedResult = EagleComposerDrafts.pruneOrphans(
            in: crowded, preserving: source,
            maximumScannedEntries: 256, maximumRemovals: 1_000
        )
        precondition(crowdedResult.scanned == 256 && crowdedResult.removed <= 24)
        precondition(distractors.allSatisfy { fm.fileExists(atPath: $0.path) })
        _ = EagleComposerDrafts.pruneOrphans(
            in: crowded, preserving: source,
            maximumScannedEntries: 1_000, maximumRemovals: 1_000
        )
        precondition(stale.allSatisfy { !fm.fileExists(atPath: $0.path) })

        let alias = base.appendingPathComponent("alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        let protected = owned(root, ext: "mov")
        try Data([3]).write(to: protected)
        let refused = EagleComposerDrafts.pruneOrphans(in: alias, preserving: source)
        precondition(refused.scanned == 0 && refused.removed == 0)
        do {
            _ = try EagleComposerMovie.importedCopy(from: source, in: alias)
            preconditionFailure("Imported into a symlinked draft root")
        } catch {
            precondition(fm.fileExists(atPath: protected.path))
        }
        print("PASS: Composer prunes only session-qualified direct files within scan and removal budgets")
    }
}
