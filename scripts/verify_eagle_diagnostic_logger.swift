import Foundation
import Combine
import Darwin

@MainActor private protocol LoggerProbe: AnyObject {
    var logs: [String] { get }
    func log(_ message: String)
    func divider()
    func enclosedlog(_ message: String)
    func flushdivider()
    func clear()
    func capture()
    func stopcapture()
    func flushToDisk()
}
extension EagleDiagnosticLogger: LoggerProbe {}
extension PublicDiagnosticLogger: LoggerProbe {}

@main private enum DiagnosticLoggerChecks {
    static let preferenceKey = "test.eagle.diagnostics.dividers"

    static func drain() async {
        // The public divider methods intentionally enqueue nested main-queue
        // work. Two queue barriers observe it without changing scheduling.
        for _ in 0..<2 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    static func directory(_ parent: URL, _ name: String) throws -> URL {
        let result = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: false)
        return result
    }

    static func text(_ root: URL, _ name: String = "eagle.log") throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    static func normalize(_ value: String) -> String {
        value.replacingOccurrences(of: "(?:lara|Eagle) started: [^\\n]+", with: "started: <date>", options: .regularExpression)
    }

    static func setDividersDisabled(_ disabled: Bool) {
        UserDefaults.standard.setVolatileDomain(
            [preferenceKey: disabled], forName: UserDefaults.argumentDomain
        )
    }

    static func streamDecoder() {
        var decoder = EagleLogStreamDecoder()
        let bytes = Array("split 🦅 across reads\nnext".utf8)
        let emojiStart = bytes.firstIndex(of: 0xF0)!
        precondition(decoder.consume(Data(bytes[0...emojiStart])).isEmpty,
                     "A partial UTF-8 scalar must remain buffered")
        precondition(decoder.consume(Data(bytes[(emojiStart + 1)...])) ==
                     ["split 🦅 across reads"], "A split UTF-8 scalar lost its line")
        precondition(decoder.consume(Data(" line\n".utf8)) == ["next line"],
                     "A partial line did not join the next pipe read")
        precondition(decoder.consume(Data([0xFF, 0x0A])) == ["�"],
                     "Malformed bytes must not discard an entire diagnostic line")
        precondition(decoder.consume(Data(repeating: 0x61, count: 100_000)).isEmpty)
        precondition(decoder.pendingByteCount == EagleLogStreamDecoder.maximumPendingBytes,
                     "A line without a newline grew without a bound")
        precondition(decoder.consume(Data([0x0A])) ==
                     [String(repeating: "a", count: EagleLogStreamDecoder.maximumPendingBytes)])
        print("PASS: split UTF-8, partial and malformed lines, bounded unterminated pipe data")
    }

    static func presentation(_ root: URL) async throws {
        let entries = ["Águila 🦅\nsecond line", "Warning: timeout", "AGUILA", "Warning: timeout", ""]
        precondition(EagleLogSearch.matches(in: entries, query: " \n\t ") == entries)
        precondition(EagleLogSearch.matches(in: entries, query: " aguila ") == [entries[0], entries[2]])
        precondition(EagleLogSearch.matches(in: entries, query: "TIMEOUT") == [entries[1], entries[3]])
        precondition(EagleLogSearch.matches(in: entries, query: "🦅\nsecond") == [entries[0]])
        precondition(EagleLogSearch.matches(in: entries, query: "missing").isEmpty)
        precondition(EagleLogSearch.matches(in: [], query: "").isEmpty)
        print("PASS: log search preserves whitespace handling, case and accent matching, order and duplicate entries")

        for disabled in [false, true] {
            setDividersDisabled(disabled)
            let ownedDirectory = try directory(root, "owned-\(disabled)")
            let publicDirectory = try directory(root, "public-\(disabled)")
            let owned = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: ownedDirectory)
            let reference = PublicDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: publicDirectory)
            let legacy: Logger = owned
            precondition(legacy === owned, "Compatibility alias introduced another logger")
            var ownEvents: [[String]] = []
            var publicEvents: [[String]] = []
            let subscriptions = [
                owned.$logs.sink { ownEvents.append($0.map(normalize)) },
                reference.$logs.sink { publicEvents.append($0.map(normalize)) },
            ]
            let pair: [any LoggerProbe] = [owned, reference]
            let actions: [(any LoggerProbe) -> Void] = [
                { $0.clear() }, { $0.log("first") }, { $0.log("first") },
                { $0.log("first") }, { $0.log("second") }, { $0.divider() },
                { $0.log("after divider") }, { $0.enclosedlog("enclosed") },
                { $0.log("after enclosed") }, { $0.enclosedlog("another") },
                { $0.flushdivider() }, { $0.log("after flush") },
                { $0.log("") }, { $0.log("UITouch ignored in disk") },
                { $0.log("12345") }, { $0.log("Águila 🦅\nsecond line") },
                { $0.log(String(repeating: "🦅", count: 2200)) },
                { $0.log(String(repeating: "a", count: 9000)) },
                { $0.clear() }, { $0.log("repeat after clear") },
                { $0.log("repeat after clear") },
            ]
            for action in actions {
                for logger in pair { action(logger) }
                await drain()
                precondition(owned.logs.map(normalize) == reference.logs.map(normalize), "Visible log parity")
                precondition(ownEvents == publicEvents, "Published event parity")
                let current = try text(ownedDirectory)
                let publicText = try text(publicDirectory, "lara.log")
                precondition(current == publicText, "File-log parity")
            }
            precondition(owned.logs == ["repeat after clear (2x)"])
            let repeated = try text(ownedDirectory)
            precondition(repeated == "repeat after clear\nrepeat after clear\n")

            for logger in pair { logger.clear() }
            await drain()
            setDividersDisabled(true)
            for index in 0..<410 {
                for logger in pair { logger.log("entry \(index)") }
            }
            await drain()
            precondition(owned.logs.count == 400 && owned.logs.first == "entry 10")
            precondition(owned.logs == reference.logs && ownEvents == publicEvents)
            // Preference is read at delivery, not captured when the logger was made.
            setDividersDisabled(false)
            for logger in pair { logger.log("grouped at runtime") }
            await drain()
            precondition(owned.logs.last == "entry 409\ngrouped at runtime")
            precondition(owned.logs == reference.logs && ownEvents == publicEvents)
            for logger in pair { logger.clear(); logger.log("UITouch filtered"); logger.log("kept") }
            await drain()
            let filtered = try text(ownedDirectory)
            precondition(filtered == "kept\n")
            for logger in pair { logger.flushToDisk(); logger.stopcapture() }
            withExtendedLifetime(subscriptions) {}
        }
        print("PASS: display/repeat/divider/clear/filter/Unicode/400-entry limits, live preferences, disk and published-event parity")
    }

    static func rotation(_ root: URL) throws {
        for mode in ["missing", "empty", "populated", "no-previous", "preservation-failure"] {
            let fixture = try directory(root, mode)
            let files = EagleLogFiles(directory: fixture)
            let previous = files.previous
            let current = files.current
            let older = files.older
            let currentData = Data(repeating: 65, count: 600 * 1024)
            let previousData = Data(repeating: 66, count: 600 * 1024)
            if mode != "missing" { try (mode == "empty" ? Data() : currentData).write(to: current) }
            if mode == "preservation-failure" {
                try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: false)
            } else if mode == "populated" { try previousData.write(to: previous) }
            let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: fixture)
            logger.flushToDisk()
            precondition(logger.logs.count == 1 && logger.logs[0].hasPrefix("Eagle started: "))
            let newCurrent = try Data(contentsOf: current)
            let separator = Data((logger.logs[0] + "\n").utf8)
            if mode == "preservation-failure" {
                precondition(newCurrent == currentData + separator, "Failed preservation must append, not erase")
            } else {
                precondition(newCurrent == separator)
                if mode == "populated" || mode == "no-previous" {
                    let preserved = try Data(contentsOf: previous)
                    precondition(preserved == Data(currentData.suffix(512 * 1024)))
                }
                if mode == "populated" {
                    let preservedOlder = try Data(contentsOf: older)
                    precondition(preservedOlder == Data(previousData.suffix(512 * 1024)))
                }
            }
            logger.stopcapture()
        }
        print("PASS: missing/empty/populated/previous-missing rotation, 512 KiB tails and preservation-failure append")
    }

    static func unsafePaths(_ root: URL) async throws {
        let manager = FileManager.default
        let sentinel = Data("KEEP ME".utf8)
        for kind in ["current-symlink", "current-dangling", "current-hardlink", "current-directory",
                     "current-fifo",
                     "previous-symlink", "older-symlink"] {
            let fixture = try directory(root, kind)
            let files = EagleLogFiles(directory: fixture)
            let victim = fixture.appendingPathComponent("victim.txt")
            try sentinel.write(to: victim)
            let original = Data("ORIGINAL LOG\n".utf8)
            switch kind {
            case "current-symlink":
                try manager.createSymbolicLink(at: files.current, withDestinationURL: victim)
            case "current-dangling":
                try manager.createSymbolicLink(
                    at: files.current,
                    withDestinationURL: fixture.appendingPathComponent("missing.txt")
                )
            case "current-hardlink":
                try manager.linkItem(at: victim, to: files.current)
            case "current-directory":
                try manager.createDirectory(at: files.current, withIntermediateDirectories: false)
            case "current-fifo":
                precondition(files.current.path.withCString { Darwin.mkfifo($0, 0o600) } == 0)
            case "previous-symlink":
                try original.write(to: files.current)
                try manager.createSymbolicLink(at: files.previous, withDestinationURL: victim)
            case "older-symlink":
                try original.write(to: files.current)
                try Data("PREVIOUS\n".utf8).write(to: files.previous)
                try manager.createSymbolicLink(at: files.older, withDestinationURL: victim)
            default: preconditionFailure("Unknown unsafe path")
            }
            let started = Date()
            let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: fixture)
            precondition(Date().timeIntervalSince(started) < 2, "Unsafe log path blocked startup")
            logger.log("attempted log write")
            if kind.hasPrefix("current-") { logger.clear() }
            logger.flushToDisk()
            await drain()
            let victimAfter = try Data(contentsOf: victim)
            precondition(victimAfter == sentinel,
                         "Unsafe \(kind) path changed another file")
            if kind == "current-dangling" {
                precondition(!manager.fileExists(atPath: fixture.appendingPathComponent("missing.txt").path),
                             "Dangling log symlink created its target")
            }
            if kind == "current-directory" {
                var isDirectory: ObjCBool = false
                precondition(manager.fileExists(atPath: files.current.path, isDirectory: &isDirectory) &&
                             isDirectory.boolValue, "Directory log path was replaced")
            }
            if kind == "current-fifo" {
                var metadata = stat()
                precondition(files.current.path.withCString { Darwin.lstat($0, &metadata) } == 0 &&
                             metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFIFO),
                             "FIFO log path was replaced")
            }
            if kind == "previous-symlink" || kind == "older-symlink" {
                let currentAfter = try Data(contentsOf: files.current)
                precondition(currentAfter.starts(with: original),
                             "Failed archive preservation truncated the current log")
            }
        }
        print("PASS: symlink, dangling, hardlink, directory and FIFO log paths do not alter other files")
    }

    static func failedClear(_ root: URL) async throws {
        let fixture = try directory(root, "failed-clear")
        let current = EagleLogFiles(directory: fixture).current
        let victim = fixture.appendingPathComponent("neighbor.txt")
        let neighbor = Data("KEEP NEIGHBOR".utf8)
        try neighbor.write(to: victim)
        try FileManager.default.createSymbolicLink(at: current, withDestinationURL: victim)
        let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: fixture)
        logger.log("visible evidence")
        await drain()
        precondition(logger.logs.contains("visible evidence"), "Fixture did not create visible evidence")
        precondition(!logger.clearWithResult(), "Blocked log clear reported success")
        logger.clear()
        await drain()
        precondition(logger.logs.contains("visible evidence"),
                     "Failed file clear hid the only visible diagnostic evidence")
        let neighborAfter = try Data(contentsOf: victim)
        precondition(neighborAfter == neighbor,
                     "Failed clear changed a neighboring file")
        let writable = try directory(root, "successful-clear")
        let workingLogger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: writable)
        workingLogger.log("remove on success")
        await drain()
        precondition(workingLogger.clearWithResult(), "Writable log clear reported failure")
        await drain()
        let persistedAfterClear = try text(writable)
        precondition(workingLogger.logs.isEmpty && persistedAfterClear.isEmpty,
                     "Successful log clear left visible or persisted bytes")
        print("PASS: failed log clear preserves visible evidence and neighboring bytes")
    }

    static func waitFor(_ value: String, logger: any LoggerProbe) async throws {
        let deadline = Date().addingTimeInterval(4)
        while !logger.logs.contains(value) {
            precondition(Date() < deadline, "Timed out waiting for captured fixture line: \(value)")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    static func writePipe(_ text: String, descriptor: Int32) {
        let data = Data(text.utf8)
        data.withUnsafeBytes { bytes in
            precondition(Darwin.write(descriptor, bytes.baseAddress!, data.count) == data.count)
        }
    }

    static func capture(_ root: URL, publicReference: Bool) async throws {
        let logger: any LoggerProbe = publicReference
            ? PublicDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
            : EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
        logger.clear()
        await drain()
        logger.capture()
        logger.capture() // Idempotent; never replace the original descriptors.
        writePipe("captured stdout\npartial", descriptor: STDOUT_FILENO)
        try await waitFor("captured stdout", logger: logger)
        writePipe(" finish\nUITouch ignored\n12345\ncaptured stderr\n", descriptor: STDERR_FILENO)
        try await waitFor("captured stderr", logger: logger)
        logger.flushToDisk()
        logger.stopcapture()
        precondition(logger.logs == ["captured stdout", "partial finish", "captured stderr"])
        let fileName = publicReference ? "lara.log" : EagleLogFiles.currentFilename
        let first = try text(root, fileName)
        precondition(first == "captured stdout\npartial finish\ncaptured stderr\n")
        logger.log("while stopped")
        await drain()
        let stopped = try text(root, fileName)
        precondition(stopped == first)
        logger.capture() // Reopen the same file, without rotation or resetting logs.
        writePipe("after reopen\n", descriptor: STDOUT_FILENO)
        try await waitFor("after reopen", logger: logger)
        logger.stopcapture()
        logger.stopcapture()
        let reopened = try text(root, fileName)
        precondition(reopened == first + "after reopen\n")
        precondition(fcntl(STDOUT_FILENO, F_GETFD) != -1 && fcntl(STDERR_FILENO, F_GETFD) != -1)
        print("PASS: \(publicReference ? "public" : "owned") fixture-only stdout/stderr, partial lines, filtering, stop/reopen and descriptor restoration")
    }

    static func concurrentOutput(_ root: URL) async throws {
        let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
        logger.clear()
        await drain()
        let workers = DispatchQueue(label: "eagle.logger.fixture", attributes: .concurrent)
        let group = DispatchGroup()
        for cycle in 0..<12 {
            logger.capture()
            for event in 0..<4 {
                group.enter()
                workers.async {
                    logger.log("concurrent \(cycle)-\(event)")
                    group.leave()
                }
            }
            logger.stopcapture()
        }
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
        logger.capture()
        logger.log("final synchronous record")
        let recordedBeforeStop = try text(root)
        precondition(recordedBeforeStop.contains("final synchronous record\n"),
                     "A successful log() returned before its file write")
        logger.stopcapture()
        await drain()
        precondition(fcntl(STDOUT_FILENO, F_GETFD) != -1 && fcntl(STDERR_FILENO, F_GETFD) != -1,
                     "Concurrent stop closed a process descriptor")

        let blocked = try directory(root, "blocked")
        let victim = blocked.appendingPathComponent("victim.txt")
        try Data("KEEP ME".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(
            at: EagleLogFiles(directory: blocked).current, withDestinationURL: victim
        )
        let unsafe = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: blocked)
        unsafe.capture()
        group.enter()
        workers.async {
            unsafe.log("blocked concurrent write")
            group.leave()
        }
        unsafe.stopcapture()
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
        let victimAfter = try Data(contentsOf: victim)
        precondition(victimAfter == Data("KEEP ME".utf8),
                     "Concurrent logging followed a blocked log path")
        print("PASS: concurrent log/capture/stop keeps descriptors usable, synchronous file writes and blocked paths intact")
    }

    static func competingStopAndRecapture(_ root: URL) throws {
        let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
        logger.capture()
        guard let gate = Mirror(reflecting: logger).descendant("captureLock") as? NSLock,
              let firstPipe = Mirror(reflecting: logger).descendant("stdoutpipe") as? Pipe else {
            preconditionFailure("Production capture gate or active pipe missing")
        }
        gate.lock()
        let started = DispatchGroup()
        let finished = DispatchGroup()
        let workers = DispatchQueue(label: "eagle.logger.lifecycle", attributes: .concurrent)
        for operation in 0..<3 {
            started.enter()
            finished.enter()
            workers.async {
                started.leave()
                if operation == 2 { logger.capture() }
                else { logger.stopcapture() }
                finished.leave()
            }
        }
        started.wait()
        precondition(finished.wait(timeout: .now() + .milliseconds(50)) == .timedOut,
                     "A competing stop or capture bypassed the lifecycle gate")
        guard let currentPipe = Mirror(reflecting: logger).descendant("stdoutpipe") as? Pipe else {
            preconditionFailure("A competing stop removed the active pipe while gated")
        }
        precondition(currentPipe === firstPipe, "A competing capture replaced the active pipe while gated")
        gate.unlock()
        finished.wait()
        logger.capture()
        logger.log("after competing lifecycle")
        logger.stopcapture()
        let recorded = try text(root)
        precondition(recorded.contains("after competing lifecycle\n"),
                     "A completed log was lost after competing lifecycle calls")
        precondition(fcntl(STDOUT_FILENO, F_GETFD) != -1 && fcntl(STDERR_FILENO, F_GETFD) != -1,
                     "Competing lifecycle calls closed stdout or stderr")
        print("PASS: two competing stops and recapture cannot cross the locked lifecycle or close the next pipe")
    }

    static func blockedOriginalOutput(_ root: URL) throws {
        var first = [Int32](repeating: -1, count: 2)
        var second = [Int32](repeating: -1, count: 2)
        precondition(Darwin.pipe(&first) == 0 && Darwin.pipe(&second) == 0)
        let savedStdout = Darwin.dup(STDOUT_FILENO)
        precondition(savedStdout >= 0)
        defer {
            _ = Darwin.dup2(savedStdout, STDOUT_FILENO)
            _ = Darwin.close(savedStdout)
            for fd in first + second where fd >= 0 { _ = Darwin.close(fd) }
        }

        // Fill the original output pipe so emit must wait for its reader.
        let flags = Darwin.fcntl(first[1], F_GETFL)
        precondition(flags >= 0 && Darwin.fcntl(first[1], F_SETFL, flags | O_NONBLOCK) == 0)
        let filler = [UInt8](repeating: 0x46, count: 4_096)
        while true {
            let written = filler.withUnsafeBytes { Darwin.write(first[1], $0.baseAddress, $0.count) }
            if written > 0 { continue }
            precondition(written == -1 && errno == EAGAIN, "Could not fill the original output pipe")
            break
        }
        precondition(Darwin.fcntl(first[1], F_SETFL, flags) == 0)
        precondition(Darwin.dup2(first[1], STDOUT_FILENO) == STDOUT_FILENO)
        _ = Darwin.close(first[1])
        first[1] = -1

        let logger = EagleDiagnosticLogger(disableLogDividersKey: preferenceKey, logDirectory: root)
        logger.capture()
        let emitter = DispatchGroup()
        emitter.enter()
        DispatchQueue.global().async {
            logger.log("blocked original output")
            emitter.leave()
        }
        let recordDeadline = Date().addingTimeInterval(2)
        while true {
            if let contents = try? text(root), contents.contains("blocked original output\n") { break }
            precondition(Date() < recordDeadline, "Background log never wrote the file")
            Thread.sleep(forTimeInterval: 0.005)
        }
        precondition(emitter.wait(timeout: .now() + .milliseconds(50)) == .timedOut,
                     "Fixture did not block the original stdout write")

        // Make the captured pipe's callback wait behind that blocked emit.
        // stopcapture must neither hold fileLock nor wait indefinitely for it.
        writePipe("callback behind blocked emit\n", descriptor: STDOUT_FILENO)
        let callbackDeadline = Date().addingTimeInterval(2)
        while true {
            if let contents = try? text(root), contents.contains("callback behind blocked emit\n") { break }
            precondition(Date() < callbackDeadline, "Captured callback never reached the file log")
            Thread.sleep(forTimeInterval: 0.005)
        }

        let stopped = DispatchGroup()
        stopped.enter()
        DispatchQueue.global().async { logger.stopcapture(); stopped.leave() }
        precondition(stopped.wait(timeout: .now() + .seconds(1)) == .success,
                     "Capture stop waited for a blocked console write")
        precondition(Darwin.dup2(second[1], STDOUT_FILENO) == STDOUT_FILENO)
        _ = Darwin.close(second[1])
        second[1] = -1
        let recaptured = DispatchGroup()
        recaptured.enter()
        DispatchQueue.global().async { logger.capture(); recaptured.leave() }
        precondition(recaptured.wait(timeout: .now() + .seconds(1)) == .success,
                     "New capture waited for an old blocked console write")
        logger.stopcapture()
        precondition(Darwin.dup2(savedStdout, STDOUT_FILENO) == STDOUT_FILENO)

        // The old emit owns the first pipe, even after stop and a new capture.
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        let readFlags = Darwin.fcntl(first[0], F_GETFL)
        precondition(readFlags >= 0 && Darwin.fcntl(first[0], F_SETFL, readFlags | O_NONBLOCK) == 0)
        let drainDeadline = Date().addingTimeInterval(2)
        while Date() < drainDeadline {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(first[0], $0.baseAddress, $0.count) }
            if count > 0 { received.append(contentsOf: buffer.prefix(count)); continue }
            if count == 0 { break }
            precondition(errno == EAGAIN || errno == EINTR, "Original pipe read failed")
            Thread.sleep(forTimeInterval: 0.005)
        }
        precondition(emitter.wait(timeout: .now() + .seconds(1)) == .success,
                     "Blocked emit did not complete after its original pipe drained")
        precondition(received.range(of: Data("blocked original output\n".utf8)) != nil,
                     "Old emit wrote to a recycled descriptor")
        var secondByte: UInt8 = 0
        precondition(Darwin.read(second[0], &secondByte, 1) == 0,
                     "Old emit leaked into the new capture's output pipe")
        precondition(fcntl(STDOUT_FILENO, F_GETFD) != -1 && fcntl(STDERR_FILENO, F_GETFD) != -1)
        print("PASS: blocked original stdout cannot hold stop/recapture, and emit stays on its original pipe")
    }

    static func main() async throws {
        let mode = CommandLine.arguments[1]
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        switch mode {
        case "stream-decoder": streamDecoder()
        case "presentation": try await presentation(root)
        case "rotation": try rotation(root)
        case "unsafe-paths": try await unsafePaths(root)
        case "failed-clear": try await failedClear(root)
        case "owned-capture": try await capture(root, publicReference: false)
        case "public-capture": try await capture(root, publicReference: true)
        case "concurrent-output": try await concurrentOutput(root)
        case "competing-lifecycle": try competingStopAndRecapture(root)
        case "blocked-original-output": try blockedOriginalOutput(root)
        default: preconditionFailure("Unknown fixture mode")
        }
    }
}
