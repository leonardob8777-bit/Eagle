import Darwin
import Foundation

@_silgen_name("fixture_native_configure") private func nativeConfigure(_ path: UnsafePointer<CChar>)
@_silgen_name("fixture_native_utils") private func nativeUtils(_ message: UnsafePointer<CChar>)
@_silgen_name("fixture_native_ds") private func nativeDS(_ message: UnsafePointer<CChar>)
@_silgen_name("fixture_native_fd_count") private func nativeCount() -> Int32
@_silgen_name("fixture_native_attempt_count") private func nativeAttempts() -> Int32
@_silgen_name("fixture_native_inode") private func nativeInode(_ index: Int32) -> UInt64
@_silgen_name("fixture_native_flags") private func nativeFlags(_ index: Int32) -> Int32

nonisolated final class MetadataFaultManager: FileManager, @unchecked Sendable {
    var deniedPath: String?
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path == deniedPath { throw CocoaError(.fileReadNoPermission) }
        return try super.attributesOfItem(atPath: path)
    }
}

@main private enum EagleLogFileChecks {
    static let fm = FileManager.default
    static let preferenceKey = "test.eagle.log.files.dividers"
    static var cases = 0

    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) {
        do { let result = try value(); precondition(result, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }

    static func child(_ root: URL, _ name: String) throws -> URL {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    static func put(_ directory: URL, _ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }

    static func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    static func inode(_ url: URL) throws -> UInt64 {
        let attributes = try fm.attributesOfItem(atPath: url.path)
        return (attributes[.systemFileNumber] as! NSNumber).uint64Value
    }

    static func names(_ files: EagleLogFiles, fileManager: FileManager = .default) -> [String] {
        files.previousSessions(fileManager: fileManager).map(\.lastPathComponent)
    }

    static func paths(_ root: URL) throws {
        let directory = try child(root, "history")
        let files = EagleLogFiles(directory: directory)
        require(files.current == directory.appendingPathComponent("eagle.log"), "current file changed")
        require(files.previous.lastPathComponent == "eagle.previous.log", "previous file changed")
        require(files.older.lastPathComponent == "eagle.previous.2.log", "older file changed")
        require(names(files).isEmpty, "missing history became a session")
        require(try fm.contentsOfDirectory(atPath: directory.path).isEmpty, "path selection wrote files")
        cases += 1

        try put(directory, "lara.log", "legacy-current")
        try put(directory, "lara.previous.log", "legacy-previous")
        try put(directory, "lara.previous.2.log", "legacy-older")
        require(names(files) == ["lara.log", "lara.previous.log"], "first Eagle session lost legacy history")
        require(files.current.lastPathComponent == "eagle.log", "legacy history selected the active sink")
        cases += 1

        try put(directory, "eagle.previous.log", "new previous")
        require(names(files) == ["eagle.previous.log", "lara.log"], "second Eagle session selected the wrong older session")
        try put(directory, "eagle.previous.2.log", "new older")
        require(names(files) == ["eagle.previous.log", "eagle.previous.2.log"], "current history fell back to legacy")
        cases += 1

        let manager = MetadataFaultManager(); manager.deniedPath = files.previous.path
        require(names(files, fileManager: manager) == ["eagle.previous.log", "eagle.previous.2.log"],
                "denied metadata silently substituted legacy evidence")
        cases += 1

        for mode in ["directory", "symlink", "dangling"] {
            let scratch = try child(root, mode)
            let currentFiles = EagleLogFiles(directory: scratch)
            try put(scratch, "lara.log", "legacy fallback")
            if mode == "directory" {
                try fm.createDirectory(at: currentFiles.previous, withIntermediateDirectories: false)
            } else {
                let backing = scratch.appendingPathComponent("backing")
                if mode == "symlink" { try Data("old node".utf8).write(to: backing) }
                try fm.createSymbolicLink(at: currentFiles.previous, withDestinationURL: backing)
            }
            require(names(currentFiles) == ["eagle.previous.log", "lara.log"], "nonregular history was hidden")
            require(currentFiles.current.lastPathComponent == "eagle.log", "invalid history changed the active sink")
            cases += 1
        }

        let invalid = try child(root, "current-directory")
        let invalidFiles = EagleLogFiles(directory: invalid)
        try fm.createDirectory(at: invalidFiles.current, withIntermediateDirectories: false)
        try put(invalid, "lara.log", "legacy")
        require(invalidFiles.current == invalid.appendingPathComponent("eagle.log"), "invalid current caused legacy fallback")
        require(names(invalidFiles) == ["lara.log"], "current sink leaked into historical sessions")
        cases += 1
        print("PASS: \(cases) log path/history cases; two-session ordering, metadata errors, nonregular entries and stable active sink")
    }

    static func drain() async {
        for _ in 0..<2 {
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        }
    }

    static func waitFor(_ line: String, logger: EagleDiagnosticLogger) async throws {
        let deadline = Date().addingTimeInterval(4)
        while !logger.logs.contains(line) {
            require(Date() < deadline, "capture did not deliver fixture line")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    static func writePipe(_ line: String) {
        let data = Data(line.utf8)
        data.withUnsafeBytes { bytes in
            require(Darwin.write(STDOUT_FILENO, bytes.baseAddress!, data.count) == data.count, "fixture stdout write failed")
        }
    }

    static func sharedWriters(_ root: URL) async throws {
        let files = EagleLogFiles(directory: root)
        let legacy = ["lara.log", "lara.previous.log", "lara.previous.2.log"]
        for (index, name) in legacy.enumerated() { try put(root, name, "legacy-\(index)") }
        let before = try legacy.map { name in
            let url = root.appendingPathComponent(name)
            return (try Data(contentsOf: url), try inode(url))
        }
        root.path.withCString { nativeConfigure($0) }
        "before-init-utils".withCString { nativeUtils($0) }
        "before-init-ds".withCString { nativeDS($0) }
        require(nativeCount() == 2, "fixture did not open both actual native helpers")
        let sharedInode = try inode(files.current)
        require(nativeInode(0) == sharedInode && nativeInode(1) == sharedInode, "native sinks differ")
        require(nativeFlags(0) & O_APPEND != 0 && nativeFlags(1) & O_APPEND != 0, "native writer lost append mode")

        let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
        logger.flushToDisk()
        require(try inode(files.current) == sharedInode, "startup rotation replaced the inode held by native writers")
        require(try text(files.previous) == "(utils) before-init-utils\n(ds) before-init-ds\n", "startup failed to preserve native pre-init lines")
        require(logger.logs.first?.hasPrefix("Eagle started: ") == true, "session separator retains the legacy name")
        let separator = try text(files.current)
        logger.log("swift-1")
        "native-between-swift".withCString { nativeUtils($0) }
        logger.log("swift-2")
        "native-ds-between-swift".withCString { nativeDS($0) }
        logger.log("swift-3")
        logger.flushToDisk()
        require(try text(files.current) == separator + "swift-1\n(utils) native-between-swift\nswift-2\n(ds) native-ds-between-swift\nswift-3\n",
                "Swift overwrote native append data")

        logger.capture()
        logger.clear()
        await drain()
        require(try inode(files.current) == sharedInode && nativeInode(0) == sharedInode && nativeInode(1) == sharedInode,
                "clear orphaned a native descriptor")
        "after-clear-utils".withCString { nativeUtils($0) }
        logger.log("after-clear-swift")
        "after-clear-ds".withCString { nativeDS($0) }
        writePipe("captured-after-clear\n")
        try await waitFor("captured-after-clear", logger: logger)
        logger.flushToDisk()
        logger.stopcapture()
        require(try text(files.current) == "(utils) after-clear-utils\nafter-clear-swift\n(ds) after-clear-ds\ncaptured-after-clear\n",
                "clear/capture split the shared log")

        "native-while-swift-stopped".withCString { nativeUtils($0) }
        let stopped = try text(files.current)
        logger.capture()
        logger.log("swift-reopened")
        "ds-after-reopen".withCString { nativeDS($0) }
        logger.flushToDisk()
        logger.stopcapture()
        require(try text(files.current) == stopped + "swift-reopened\n(ds) ds-after-reopen\n", "stop/reopen selected a different sink")
        require(try inode(files.current) == sharedInode && nativeInode(0) == sharedInode && nativeInode(1) == sharedInode,
                "stop/reopen changed the shared inode")
        for (index, name) in legacy.enumerated() {
            let url = root.appendingPathComponent(name)
            require(try Data(contentsOf: url) == before[index].0 && inode(url) == before[index].1,
                    "active logging or clear changed legacy history")
        }
        print("PASS: actual native fd helpers opened before Swift; shared inode, O_APPEND interleaving, rotation, clear and capture stop/reopen")
    }

    static func section(_ report: String, _ title: String) -> String {
        let after = report.components(separatedBy: title).last!
        return after.components(separatedBy: "\n\n").first ?? after
    }

    static func invalidCurrent(_ root: URL, directory: Bool) throws {
        let files = EagleLogFiles(directory: root)
        let legacy = root.appendingPathComponent("lara.log")
        let legacyData = Data("legacy evidence must not become the active sink\n".utf8)
        try legacyData.write(to: legacy)
        let legacyInode = try inode(legacy)
        let protectedData = Data("unwritable Eagle current\n".utf8)
        if directory {
            try fm.createDirectory(at: files.current, withIntermediateDirectories: false)
        } else {
            try protectedData.write(to: files.current)
            try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: files.current.path)
        }
        root.path.withCString { nativeConfigure($0) }
        "native-must-not-fallback".withCString { nativeUtils($0); nativeDS($0) }
        require(nativeCount() == 0 && nativeAttempts() >= 2,
                "invalid Eagle current did not stop native file opens")
        let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
        logger.log("Swift must not fall back")
        logger.clear()
        logger.flushToDisk()
        logger.stopcapture()
        require(try Data(contentsOf: legacy) == legacyData && inode(legacy) == legacyInode,
                "an unavailable Eagle current redirected writes or clear to legacy")
        if directory {
            let attributes = try fm.attributesOfItem(atPath: files.current.path)
            require(attributes[.type] as? FileAttributeType == .typeDirectory, "invalid current directory was replaced")
        } else {
            require(try Data(contentsOf: files.current) == protectedData, "unwritable current was replaced")
        }
        print("PASS: invalid current \(directory ? "directory" : "permissions") never redirects Swift or native writers to legacy")
    }

    static func reports(_ root: URL) throws {
        let files = EagleLogFiles(directory: root)
        try put(root, "eagle.log", "EAGLE-CURRENT 0x12345678\n")
        try put(root, "lara.log", "LEGACY-CURRENT 12345678-1234-5678-ABCD-123456789012\n")
        try put(root, "lara.previous.log", "LEGACY-PREVIOUS\n")
        try put(root, "lara.previous.2.log", "LEGACY-OLDER\n")
        let originals = try ["lara.log", "lara.previous.log", "lara.previous.2.log"].map {
            try Data(contentsOf: root.appendingPathComponent($0))
        }
        var reportURLs: [URL] = []
        func report() throws -> String {
            let url = try FixturePrepareReport.writeReport(metadata: "fixture metadata", attemptCheckpoint: "fixture checkpoint")
            require(url.deletingLastPathComponent().lastPathComponent == "EaglePrepareReports", "report escaped scratch report folder")
            let suffix = reportURLs.isEmpty ? "" : "-\(reportURLs.count + 1)"
            require(url.lastPathComponent == "Eagle-Prepare-Diagnostic-19700101-000000\(suffix).txt",
                    "report did not preserve the original name or resolve a same-second collision")
            reportURLs.append(url)
            let result = try text(url)
            require(!result.contains("0x12345678") && !result.contains("12345678-1234-5678-ABCD-123456789012"), "report leaked unredacted fixture identifiers")
            require(result.contains("EAGLE-CURRENT <address>"), "report current path does not use Eagle")
            return result
        }
        let first = try report()
        require(section(first, "Previous app session").contains("LEGACY-CURRENT <uuid>"), "first report lost latest legacy history")
        require(section(first, "Older app session").contains("LEGACY-PREVIOUS"), "first report selected wrong older history")
        try put(root, "eagle.previous.log", "EAGLE-PREVIOUS\n")
        let second = try report()
        require(section(second, "Previous app session").contains("EAGLE-PREVIOUS"), "second report selected stale previous")
        require(section(second, "Older app session").contains("LEGACY-CURRENT <uuid>"), "second report lost latest legacy older history")
        require(try text(reportURLs[0]) == first, "refresh overwrote the previous report")
        try put(root, "eagle.previous.2.log", "EAGLE-OLDER\n")
        let third = try report()
        require(section(third, "Previous app session").contains("EAGLE-PREVIOUS"), "third report lost previous Eagle session")
        require(section(third, "Older app session").contains("EAGLE-OLDER"), "third report fell back to legacy")
        require(!third.contains("LEGACY-"), "legacy history displaced complete Eagle history")
        try fm.removeItem(at: files.previous)
        try fm.createDirectory(at: files.previous, withIntermediateDirectories: false)
        let invalid = try report()
        let previousSection = section(invalid, "Previous app session")
        require(previousSection.contains("<could not read:") || previousSection.contains("<not available>"), "invalid selected history hid its read error")
        require(!previousSection.contains("LEGACY-CURRENT"), "invalid selected history silently fell back to legacy")
        let outside = root.appendingPathComponent("outside-logs.txt")
        try Data("PRIVATE-OUTSIDE-LOG\n".utf8).write(to: outside)
        try fm.removeItem(at: files.previous)
        try fm.createSymbolicLink(at: files.previous, withDestinationURL: outside)
        let linkedHistory = try report()
        require(section(linkedHistory, "Previous app session").contains("<not available>"),
                "linked history did not expose an unavailable selected log")
        require(!linkedHistory.contains("PRIVATE-OUTSIDE-LOG"), "report followed a linked previous log")
        try fm.removeItem(at: files.current)
        try fm.createSymbolicLink(at: files.current, withDestinationURL: outside)
        let linkedCurrent = try text(FixturePrepareReport.writeReport(
            metadata: "fixture metadata", attemptCheckpoint: "fixture checkpoint"
        ))
        require(section(linkedCurrent, "Current app session").contains("<not available>"),
                "linked current log did not expose an unavailable selected log")
        require(!linkedCurrent.contains("PRIVATE-OUTSIDE-LOG"), "report followed a linked current log")
        for (index, name) in ["lara.log", "lara.previous.log", "lara.previous.2.log"].enumerated() {
            require(try Data(contentsOf: root.appendingPathComponent(name)) == originals[index], "report mutated legacy evidence")
        }
        print("PASS: actual report writer refreshes logs without replacing previous reports, redacts identifiers and exposes selected read errors")
    }

    static func linkedReportFolder(_ root: URL) throws {
        let outside = try child(root, "outside")
        let reports = root.appendingPathComponent("EaglePrepareReports", isDirectory: true)
        try fm.createSymbolicLink(at: reports, withDestinationURL: outside)
        let result = try? FixturePrepareReport.writeReport(
            metadata: "fixture metadata", attemptCheckpoint: "fixture checkpoint"
        )
        require(result == nil, "report accepted a linked destination folder")
        require(try fm.contentsOfDirectory(atPath: outside.path).isEmpty,
                "report wrote through a linked destination folder")
        print("PASS: linked report destination rejected without writing outside Documents")
    }

    static func reportRetention(_ root: URL) throws {
        var latest: URL?
        for _ in 0..<15 {
            latest = try FixturePrepareReport.writeReport(
                metadata: "fixture metadata", attemptCheckpoint: "fixture checkpoint"
            )
        }
        let reports = root.appendingPathComponent("EaglePrepareReports", isDirectory: true)
        let names = try fm.contentsOfDirectory(atPath: reports.path)
        require(names.filter { $0.hasSuffix(".txt") }.count == 10,
                "report retention lost its ten-file bound")
        require(latest.map { fm.fileExists(atPath: $0.path) } == true,
                "retention deleted the newly published report")
        let staging = root.appendingPathComponent("private-staging", isDirectory: true)
        require(try fm.contentsOfDirectory(atPath: staging.path).isEmpty,
                "report staging left a private temporary file")
        print("PASS: fifteen atomic reports retain ten, preserve newest and clean staging")
    }

    static func swappedReportFolder(_ root: URL) throws {
        let reports = try child(root, "EaglePrepareReports")
        let outside = try child(root, "outside")
        let saved = "Eagle-Prepare-Diagnostic-saved.txt"
        let old = "Eagle-Prepare-Diagnostic-old.txt"
        let oldUppercase = "Eagle-Prepare-Diagnostic-old.TXT"
        try put(reports, saved, "saved")
        try put(reports, old, "old")
        try put(reports, oldUppercase, "old uppercase")
        try put(outside, old, "outside must remain")
        let descriptor = reports.path.withCString { Darwin.open($0, O_RDONLY | O_DIRECTORY) }
        require(descriptor >= 0, "report directory could not be opened")
        defer { _ = Darwin.close(descriptor) }
        let moved = root.appendingPathComponent("moved", isDirectory: true)
        try fm.moveItem(at: reports, to: moved)
        try fm.createSymbolicLink(at: reports, withDestinationURL: outside)
        FixturePrepareReport.pruneReports(in: descriptor, keeping: 1, preserving: saved)
        require(try fm.contentsOfDirectory(atPath: moved.path) == [saved],
                "pruning did not stay inside the opened directory")
        require(try text(outside.appendingPathComponent(old)) == "outside must remain",
                "pruning followed a swapped report folder")
        print("PASS: pruning stays on the opened directory after pathname swap")
    }

    static func swappedBeforePublish(_ root: URL) throws {
        let result = try? FixturePrepareReport.writeReport(
            metadata: "fixture metadata", attemptCheckpoint: "fixture checkpoint"
        )
        require(result == nil, "report returned a URL after its folder moved")
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        let moved = root.appendingPathComponent("moved", isDirectory: true)
        let staging = root.appendingPathComponent("private-staging", isDirectory: true)
        require(try fm.contentsOfDirectory(atPath: outside.path).isEmpty,
                "report published through the swapped visible path")
        require(try fm.contentsOfDirectory(atPath: moved.path).count == 12,
                "failed publication pruned prior reports in the moved directory")
        require(try fm.contentsOfDirectory(atPath: staging.path).isEmpty,
                "report left a private temporary file after the failed publication")
        print("PASS: swapped folder during publication fails closed and cleans both locations")
    }

    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let defaults = UserDefaults.standard
        let prior = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain([preferenceKey: true], forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(prior, forName: UserDefaults.argumentDomain) }
        switch CommandLine.arguments[1] {
        case "paths": try paths(root)
        case "shared-writers": try await sharedWriters(root)
        case "reports": try reports(root)
        case "linked-report-folder": try linkedReportFolder(root)
        case "report-retention": try reportRetention(root)
        case "swapped-report-folder": try swappedReportFolder(root)
        case "swapped-before-publish": try swappedBeforePublish(root)
        case "invalid-current-directory": try invalidCurrent(root, directory: true)
        case "invalid-current-permission": try invalidCurrent(root, directory: false)
        default: preconditionFailure("Unknown isolated fixture mode")
        }
    }
}
