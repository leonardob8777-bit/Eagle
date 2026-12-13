nonisolated final class FixtureInstallProbe: @unchecked Sendable {
    static let shared = FixtureInstallProbe()
    private let lock = NSLock()
    private var shouldBlock = false
    private var calls = 0
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)

    func setBlocked(_ value: Bool) {
        lock.lock()
        shouldBlock = value
        lock.unlock()
    }

    func discover() -> String? {
        lock.lock()
        calls += 1
        let block = shouldBlock
        lock.unlock()
        if block {
            entered.signal()
            _ = release.wait(timeout: .now() + 5)
        }
        return nil
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
}

nonisolated enum EaglePosterBoardUUID {
    static func discoverAndSave() -> String? { FixtureInstallProbe.shared.discover() }
    static func supportsSavedUUID() -> Bool { false }
    static var saved: String? { nil }
}
nonisolated enum EagleTendiesProvider {
    static let collections = "collections"
    static let mercury = "mercury"
    static let photos = "photos"
}
nonisolated struct PosterBoardInstallResult {
    let destination: URL
    let wasCreated: Bool
}
@MainActor final class FixtureLog { func log(_ message: String) {} }
@MainActor let globallogger = FixtureLog()

extension PosterBoardWriter {
    static func checkRefresh(
        _ url: URL, read: ((URL) throws -> Data)? = nil,
        write: ((Data, URL) throws -> Void)? = nil
    ) throws {
        try writeRefreshPreferences(
            at: url, read: read ?? { try Data(contentsOf: $0) },
            write: write ?? { try $0.write(to: $1, options: .atomic) }
        )
    }
    static func checkStaging<T>(_ source: URL, name: String, documents: URL, operation: (URL) throws -> T) throws -> T {
        try withStagedDescriptor(descriptor: source, destinationName: name, documents: documents, operation: operation)
    }
}

enum FixtureFailure: Error { case stop }

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let preferences = root.appendingPathComponent("preferences.plist")
        let original: [String: Any] = ["preserved": "Eagle", "nested": ["enabled": true], "number": 7,
            "PBF_LOCALE_DID_CHANGE": true, "PBF_RESET_FILE_PROTECTIONS": false]
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            try PropertyListSerialization.data(fromPropertyList: original, format: format, options: 0).write(to: preferences)
            try PosterBoardWriter.checkRefresh(preferences)
            var observedFormat = PropertyListSerialization.PropertyListFormat.openStep
            let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: preferences), options: [], format: &observedFormat) as! [String: Any]
            precondition(observedFormat == format && values["preserved"] as? String == "Eagle" && values["number"] as? Int == 7)
            precondition(NSDictionary(dictionary: values["nested"] as! [String: Any]).isEqual(to: ["enabled": true]))
            precondition(values["PBF_LOCALE_DID_CHANGE"] as? Bool == false && values["PBF_RESET_FILE_PROTECTIONS"] as? Bool == true)
        }
        for data in [Data(), Data("broken plist".utf8), try PropertyListSerialization.data(fromPropertyList: ["array"], format: .binary, options: 0)] {
            try data.write(to: preferences)
            var writes = 0
            do {
                try PosterBoardWriter.checkRefresh(preferences, write: { _, _ in writes += 1 })
                preconditionFailure("Malformed/non-dictionary preferences were accepted")
            } catch {}
            let preserved = try Data(contentsOf: preferences)
            precondition(writes == 0 && preserved == data)
        }
        let beforeReadFailure = try Data(contentsOf: preferences)
        for error in [NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError),
            NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError),
            NSError(domain: NSPOSIXErrorDomain, code: 13)] {
            var writes = 0
            do {
                try PosterBoardWriter.checkRefresh(preferences, read: { _ in throw error }, write: { _, _ in writes += 1 })
                preconditionFailure("Failed preference read was accepted")
            } catch {}
            let preserved = try Data(contentsOf: preferences)
            precondition(writes == 0 && preserved == beforeReadFailure)
        }
        let missing = root.appendingPathComponent("new-preferences.plist")
        try PosterBoardWriter.checkRefresh(missing)
        let created = try PropertyListSerialization.propertyList(from: Data(contentsOf: missing), options: [], format: nil) as! [String: Any]
        precondition(created.count == 2)

        let dangling = root.appendingPathComponent("dangling-preferences.plist")
        let missingTarget = root.appendingPathComponent("missing-target.plist")
        try fm.createSymbolicLink(at: dangling, withDestinationURL: missingTarget)
        do {
            try PosterBoardWriter.checkRefresh(dangling)
            preconditionFailure("A dangling preferences link was replaced")
        } catch {}
        let linkDestination = try fm.destinationOfSymbolicLink(atPath: dangling.path)
        precondition(linkDestination == missingTarget.path && !fm.fileExists(atPath: missingTarget.path))

        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: documents, withIntermediateDirectories: false)
        let name = "SAME-DESCRIPTOR-NAME"
        let preexisting = documents.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: preexisting, withIntermediateDirectories: false)
        let marker = preexisting.appendingPathComponent("user-data")
        try Data("previous contents".utf8).write(to: marker)
        let source = root.appendingPathComponent("source", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        try Data("descriptor".utf8).write(to: source.appendingPathComponent("payload"))
        let before = Set(try fm.contentsOfDirectory(atPath: documents.path))
        do {
            try PosterBoardWriter.checkStaging(source, name: name, documents: documents) { _ -> Void in
                preconditionFailure("Existing flat staging path was replaced")
            }
            preconditionFailure("Expected flat staging collision")
        } catch {}
        let afterCollision = Set(try fm.contentsOfDirectory(atPath: documents.path))
        let retained = try Data(contentsOf: marker)
        precondition(afterCollision == before && retained == Data("previous contents".utf8))
        let newName = "NEW-DESCRIPTOR-NAME"
        var stagedURL: URL?
        let value = try PosterBoardWriter.checkStaging(source, name: newName, documents: documents) { staged in
            stagedURL = staged
            precondition(staged == documents.appendingPathComponent(newName, isDirectory: true))
            let copied = try Data(contentsOf: staged.appendingPathComponent("payload"))
            precondition(copied == Data("descriptor".utf8))
            return 7
        }
        precondition(value == 7 && !fm.fileExists(atPath: stagedURL!.path))
        for sourceURL in [source, root.appendingPathComponent("missing-source")] {
            do {
                try PosterBoardWriter.checkStaging(sourceURL, name: newName, documents: documents) { _ -> Void in throw FixtureFailure.stop }
                preconditionFailure("Expected staging failure")
            } catch {}
            let after = Set(try fm.contentsOfDirectory(atPath: documents.path))
            let retained = try Data(contentsOf: marker)
            precondition(after == before && retained == Data("previous contents".utf8))
        }
        let destination = root.appendingPathComponent("imported", isDirectory: true)
        try PosterBoardWriter.checkStaging(source, name: newName, documents: documents) { staged in
            try fm.moveItem(at: staged, to: destination)
        }
        let imported = try Data(contentsOf: destination.appendingPathComponent("payload"))
        precondition(imported == Data("descriptor".utf8))
        let afterMove = Set(try fm.contentsOfDirectory(atPath: documents.path))
        precondition(afterMove == before)

        let probe = FixtureInstallProbe.shared
        probe.setBlocked(true)
        let firstFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try PosterBoardWriter.install(descriptor: source)
                preconditionFailure("First import unexpectedly succeeded")
            } catch AnimatedWallpaperError.posterBoardNotFound {
                firstFinished.signal()
            } catch {
                preconditionFailure("Unexpected first import result: \(error)")
            }
        }
        precondition(probe.entered.wait(timeout: .now() + 5) == .success)
        do {
            _ = try PosterBoardWriter.install(descriptor: source)
            preconditionFailure("Concurrent import unexpectedly succeeded")
        } catch AnimatedWallpaperError.installationFailed {}
        precondition(probe.callCount == 1, "Concurrent import entered the shared bridge")
        probe.release.signal()
        precondition(firstFinished.wait(timeout: .now() + 5) == .success)
        probe.setBlocked(false)
        do {
            _ = try PosterBoardWriter.install(descriptor: source)
            preconditionFailure("Import without a container unexpectedly succeeded")
        } catch AnimatedWallpaperError.posterBoardNotFound {}
        precondition(probe.callCount == 2, "Install lock was not released after failure")
        print("PASS: refresh preserves XML and binary preferences, rejects unreadable or malformed entries, and creates genuinely missing preferences")
        print("PASS: import keeps its flat staging path, refuses collisions and cleans owned temporary copies on every tested exit")
        print("PASS: concurrent PosterBoard imports cannot overlap the shared bridge, and failure releases the gate")
    }
}
