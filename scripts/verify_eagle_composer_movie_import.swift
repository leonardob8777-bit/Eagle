import Foundation

@main
enum ComposerMovieChecks {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "eagle-composer-movie-check-\(UUID().uuidString)", isDirectory: true
        )
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("selected.mov")
        let bytes = Data(repeating: 0x5a, count: 128 * 1024)
        try bytes.write(to: source)
        var movie: EagleComposerMovie? = try EagleComposerMovie.importedCopy(from: source, in: root)
        let copy = movie!.url
        precondition(copy != source && copy.lastPathComponent.hasPrefix("EagleMatch-"))
        let copiedBytes = try Data(contentsOf: copy)
        precondition(copiedBytes == bytes)
        try Data([1]).write(to: source)
        let retainedBytes = try Data(contentsOf: copy)
        precondition(retainedBytes == bytes, "Source mutation altered the owned copy")
        movie = nil
        precondition(!fm.fileExists(atPath: copy.path), "Released movie lease retained its copy")

        try bytes.write(to: source)
        var replacedMovie: EagleComposerMovie? = try EagleComposerMovie.importedCopy(from: source, in: root)
        let changedPath = replacedMovie!.url
        let movedOwned = root.appendingPathComponent("moved-owned.mov")
        try fm.moveItem(at: changedPath, to: movedOwned)
        let marker = Data([0xca, 0xfe])
        try marker.write(to: changedPath)
        replacedMovie = nil
        let replacement = try Data(contentsOf: changedPath)
        precondition(replacement == marker && fm.fileExists(atPath: movedOwned.path),
                     "Movie lease removed a replacement file")
        try fm.removeItem(at: changedPath)
        try fm.removeItem(at: movedOwned)

        let tooLarge = root.appendingPathComponent("too-large.mov")
        precondition(fm.createFile(atPath: tooLarge.path, contents: Data([1])))
        let handle = try FileHandle(forWritingTo: tooLarge)
        try handle.truncate(atOffset: UInt64(EagleComposerMovie.maximumBytes + 1))
        try handle.close()
        do {
            _ = try EagleComposerMovie.importedCopy(from: tooLarge, in: root)
            preconditionFailure("Oversized movie was accepted")
        } catch let error as EagleComposerError {
            precondition(error == .videoTooLarge)
        }

        let linked = root.appendingPathComponent("linked.mov")
        try fm.createSymbolicLink(at: linked, withDestinationURL: source)
        do {
            _ = try EagleComposerMovie.importedCopy(from: linked, in: root)
            preconditionFailure("Linked source was accepted")
        } catch {
            precondition(fm.fileExists(atPath: source.path))
        }

        let occupied = root.appendingPathComponent("occupied.mov")
        let sentinel = Data([0xca, 0xfe])
        try sentinel.write(to: occupied)
        do {
            try EagleBoundedDownloadedData.copyLocalFile(source, to: occupied, maximumBytes: bytes.count)
            preconditionFailure("Occupied output was replaced")
        } catch {
            let preservedBytes = try Data(contentsOf: occupied)
            precondition(preservedBytes == sentinel)
        }

        // Grow a regular source after the destination has been opened, while
        // the bounded copier is still writing. Its final length check must
        // fail and its defer must remove the partial destination.
        let growing = root.appendingPathComponent("growing.mov")
        precondition(fm.createFile(atPath: growing.path, contents: Data([1])))
        let growingLength = 128 * 1024 * 1024
        let growingHandle = try FileHandle(forWritingTo: growing)
        try growingHandle.truncate(atOffset: UInt64(growingLength))
        let partial = root.appendingPathComponent("partial.mov")
        let growingCopy = Task.detached { () -> Bool in
            do {
                try EagleBoundedDownloadedData.copyLocalFile(
                    growing, to: partial, maximumBytes: EagleComposerMovie.maximumBytes
                )
                return false
            } catch let error as URLError {
                return error.code == .dataLengthExceedsMaximum
            } catch {
                return false
            }
        }
        var sawPartialCopy = false
        for _ in 0..<2_000 {
            if let attributes = try? fm.attributesOfItem(atPath: partial.path),
               let length = attributes[.size] as? Int,
               length >= 1_048_576, length < growingLength / 2 {
                sawPartialCopy = true
                break
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(sawPartialCopy, "Could not observe a source copy in progress")
        try growingHandle.seekToEnd()
        try growingHandle.write(contentsOf: Data([2]))
        try growingHandle.close()
        let rejectedGrowth = await growingCopy.value
        precondition(rejectedGrowth, "A source that grew during copying was accepted")
        precondition(!fm.fileExists(atPath: partial.path), "Growing source left a partial copy")

        let cancelled = await Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try EagleComposerMovie.importedCopy(from: source, in: root)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }.value
        precondition(cancelled, "Cancelled transfer created a movie copy")
        let names = try fm.contentsOfDirectory(atPath: root.path)
        precondition(!names.contains(where: { $0.hasPrefix("EagleMatch-") }), "Failed transfer left a draft")
        print("PASS: Composer movie copy is bounded, owned, cancellable and rejects growing sources and occupied paths")
    }
}
