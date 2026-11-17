import Foundation

/// Inject failures only at the scratch copy and publish steps.
nonisolated final class FaultingFileManager: FileManager, @unchecked Sendable {
    enum Fault: Equatable {
        case partialCopy
        case publication
        case publicationWithCollision
        case destinationChanged(savedAt: URL)
    }

    let fault: Fault
    let destination: URL
    let externalBytes: Data

    init(fault: Fault, destination: URL, externalBytes: Data) {
        self.fault = fault
        self.destination = destination
        self.externalBytes = externalBytes
        super.init()
    }

    override func copyItem(at srcURL: URL, to dstURL: URL) throws {
        if fault == .partialCopy && dstURL.lastPathComponent == "replacement" {
            try Data("partial copy".utf8).write(to: dstURL)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try super.copyItem(at: srcURL, to: dstURL)
        if case let .destinationChanged(savedAt) = fault, dstURL.lastPathComponent == "replacement" {
            try super.moveItem(at: destination, to: savedAt)
            try externalBytes.write(to: destination)
        }
    }

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.lastPathComponent == "replacement" && dstURL.path == destination.path {
            if fault == .publicationWithCollision {
                precondition(!fileExists(atPath: destination.path))
                try externalBytes.write(to: destination)
            }
            throw CocoaError(.fileWriteFileExists)
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let original = Data("original destination".utf8)
        let replacement = Data("selected source".utf8)
        let unrelated = Data("other writer's file".utf8)
        let source = root.appendingPathComponent("source.txt")
        let destination = root.appendingPathComponent("destination.txt")
        try replacement.write(to: source)
        try original.write(to: destination)

        func expectBytes(_ expected: Data, at url: URL) throws {
            let actual = try Data(contentsOf: url)
            precondition(actual == expected, "Unexpected bytes at \(url.lastPathComponent)")
        }

        func stagingDirectories() throws -> [URL] {
            try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix(".eagle-copy-") }
        }

        func expectCleanStaging() throws {
            let directories = try stagingDirectories()
            precondition(directories.isEmpty, "A finished operation leaked staging")
        }

        // A collision during an ordinary copy must preserve both existing files.
        do {
            try EagleLocalFileCopy.copy(from: source, to: destination, prepareDestination: { _ in
                preconditionFailure("An ordinary copy must never prepare an existing file for replacement")
            })
            preconditionFailure("An ordinary copy replaced an occupied name")
        } catch {}
        try expectBytes(original, at: destination)
        try expectBytes(replacement, at: source)
        try expectCleanStaging()

        let absent = root.appendingPathComponent("absent.txt")
        try EagleLocalFileCopy.copy(from: source, to: absent, replacing: true, prepareDestination: { _ in
            preconditionFailure("An absent target needs no replacement preparation")
        })
        try expectBytes(replacement, at: absent)
        try expectCleanStaging()

        // A successful replacement publishes the complete copy and keeps the source.
        var prepared: [String] = []
        try EagleLocalFileCopy.copy(from: source, to: destination, replacing: true, prepareDestination: { url in
            precondition(try! Data(contentsOf: url) == original)
            prepared.append(url.path)
        })
        precondition(prepared == [destination.path])
        try expectBytes(replacement, at: destination)
        try expectBytes(replacement, at: source)
        try expectCleanStaging()

        let sourceFolder = root.appendingPathComponent("source-folder", isDirectory: true)
        let destinationFolder = root.appendingPathComponent("destination-folder", isDirectory: true)
        try fm.createDirectory(at: sourceFolder, withIntermediateDirectories: false)
        try fm.createDirectory(at: destinationFolder, withIntermediateDirectories: false)
        try replacement.write(to: sourceFolder.appendingPathComponent("new.txt"))
        try original.write(to: destinationFolder.appendingPathComponent("old.txt"))
        try EagleLocalFileCopy.copy(from: sourceFolder, to: destinationFolder, replacing: true)
        try expectBytes(replacement, at: destinationFolder.appendingPathComponent("new.txt"))
        try expectBytes(replacement, at: sourceFolder.appendingPathComponent("new.txt"))
        precondition(!fm.fileExists(atPath: destinationFolder.appendingPathComponent("old.txt").path))
        try expectCleanStaging()

        // Both actual missing input and a partially prepared copy leave the destination in place.
        try original.write(to: destination)
        let missing = root.appendingPathComponent("missing-source.txt")
        do {
            try EagleLocalFileCopy.copy(from: missing, to: destination, replacing: true, prepareDestination: { _ in
                preconditionFailure("The destination was touched before the missing source was detected")
            })
            preconditionFailure("A missing source cannot replace a destination")
        } catch {}
        try expectBytes(original, at: destination)
        try expectCleanStaging()

        let partialCopy = FaultingFileManager(fault: .partialCopy, destination: destination, externalBytes: unrelated)
        do {
            try EagleLocalFileCopy.copy(
                from: source, to: destination, replacing: true, fileManager: partialCopy,
                prepareDestination: { _ in preconditionFailure("The destination was touched after a partial copy") }
            )
            preconditionFailure("A partial copy was published")
        } catch {
            precondition((error as NSError).code == NSFileWriteOutOfSpaceError)
        }
        try expectBytes(original, at: destination)
        try expectBytes(replacement, at: source)
        try expectCleanStaging()

        // After a failed publish the original is restored, unless another writer took the name.
        let blocked = FaultingFileManager(fault: .publication, destination: destination, externalBytes: unrelated)
        do {
            try EagleLocalFileCopy.copy(from: source, to: destination, replacing: true, fileManager: blocked)
            preconditionFailure("An injected publish failure went unreported")
        } catch {
            precondition((error as NSError).code == NSFileWriteFileExistsError)
        }
        try expectBytes(original, at: destination)
        try expectCleanStaging()

        // A different item placed at the destination during staging must not be replaced.
        let saved = root.appendingPathComponent("saved-by-other-writer.txt")
        let destinationChanged = FaultingFileManager(
            fault: .destinationChanged(savedAt: saved), destination: destination, externalBytes: unrelated
        )
        do {
            try EagleLocalFileCopy.copy(
                from: source, to: destination, replacing: true, fileManager: destinationChanged,
                prepareDestination: { _ in preconditionFailure("The new destination was touched") }
            )
            preconditionFailure("An item placed during staging was replaced")
        } catch {
            precondition(error.localizedDescription == "The destination changed while preparing the copy.")
        }
        try expectBytes(unrelated, at: destination)
        try expectBytes(original, at: saved)
        try expectBytes(replacement, at: source)
        try expectCleanStaging()

        try original.write(to: destination)
        let collision = FaultingFileManager(
            fault: .publicationWithCollision, destination: destination, externalBytes: unrelated
        )
        do {
            try EagleLocalFileCopy.copy(from: source, to: destination, replacing: true, fileManager: collision)
            preconditionFailure("A blocked restore went unreported")
        } catch {
            let directories = try stagingDirectories()
            precondition(directories.count == 1, "The only remaining staging folder must contain the recovery copy")
            let backup = directories[0].appendingPathComponent("original")
            try expectBytes(original, at: backup)
            // Enumeration can canonicalize /var to /private/var on macOS.
            let suppliedPath = root.appendingPathComponent(directories[0].lastPathComponent)
                .appendingPathComponent("original").path
            precondition(error.localizedDescription.contains(suppliedPath), "Recovery path was not reported")
        }
        try expectBytes(unrelated, at: destination)
        try expectBytes(replacement, at: source)
        print("PASS: file/folder replacement, ordinary collision, missing and partial source, changed destination, restored original and preserved recovery path")
    }
}
