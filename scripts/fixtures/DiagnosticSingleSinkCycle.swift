import Darwin
import Foundation

@_silgen_name("fixture_native_configure")
private nonisolated func nativeConfigure(_ directory: UnsafePointer<CChar>)
@_silgen_name("fixture_native_ds")
private nonisolated func nativeDS(_ message: UnsafePointer<CChar>)
@_silgen_name("fixture_native_utils")
private nonisolated func nativeUtils(_ message: UnsafePointer<CChar>)
@_silgen_name("eagle_candidate_is_uncertain")
private nonisolated func sinkUncertain() -> Int32
@_silgen_name("eagle_candidate_pending_bytes")
private nonisolated func sinkPendingBytes() -> Int
@_silgen_name("eagle_candidate_fail_after_first_byte")
private nonisolated func failNextWrite()
@_silgen_name("eagle_candidate_fail_before_write")
private nonisolated func failBeforeWrite()

private var activeLogger: EagleDiagnosticLogger?

@_cdecl("fixture_swift_callback")
nonisolated func fixtureSwiftCallback(_ pointer: UnsafePointer<CChar>?) {
    guard let pointer else { return }
    let message = "(ds) " + String(cString: pointer)
    DispatchQueue.main.async {
        activeLogger?.presentNativeLog(message)
    }
}

@main private enum DiagnosticSingleSinkCycle {
    static func callNative(_ message: String) {
        message.withCString { nativeDS($0) }
    }

    static func text(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    static func waitForUI(_ message: String, logger: EagleDiagnosticLogger) {
        let deadline = Date().addingTimeInterval(2)
        while !logger.logs.contains(where: { $0.contains(message) }) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(logger.logs.contains(where: { $0.contains(message) }),
                     "native callback did not reach UI: \(message)")
    }

    static func waitForNotice(_ expected: String?, logger: EagleDiagnosticLogger) {
        let deadline = Date().addingTimeInterval(2)
        while logger.filePersistenceNotice != expected && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(logger.filePersistenceNotice == expected,
                     "incorrect visible file status: \(String(describing: logger.filePersistenceNotice))")
    }

    static func waitForUIRemoval(_ message: String, logger: EagleDiagnosticLogger) {
        let deadline = Date().addingTimeInterval(2)
        while logger.logs.contains(where: { $0.contains(message) }) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(!logger.logs.contains(where: { $0.contains(message) }),
                     "clear left an old UI line: \(message)")
    }

    static func waitForDisk(_ expected: [String], at url: URL) throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            let lines = try text(url).components(separatedBy: .newlines)
            if expected.allSatisfy({ line in lines.filter { $0 == line }.count == 1 }) {
                return
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let lines = try text(url).components(separatedBy: .newlines)
        precondition(expected.allSatisfy({ line in lines.filter { $0 == line }.count == 1 }),
                     "UI received stdout/stderr before the file did")
    }

    static func main() throws {
        let mode = CommandLine.arguments[1]
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let current = directory.appendingPathComponent("eagle.log")
        let victim = directory.appendingPathComponent("victim.txt")
        if ["recovered", "recovered-clear", "recovery-fault", "overflow",
            "pending-second-owner", "crash-pending"].contains(mode) {
            try Data("victim-content\n".utf8).write(to: victim)
            try FileManager.default.createSymbolicLink(at: current, withDestinationURL: victim)
        } else if mode != "crash-next-launch" {
            try Data("previous-session\n".utf8).write(to: current)
        }
        if mode == "bridge" {
            // Exercise the real Prepare bridge and getbmhash worker route
            // against the projected single owner, without device access.
            let logger = globallogger
            activeLogger = logger
            logger.capture()
            waitForNotice(nil, logger: logger)
            let hash = String(repeating: "a", count: 64)
            try Data((hash + "\n").utf8).write(to: directory.appendingPathComponent("active"))
            let worker = DispatchGroup()
            worker.enter()
            DispatchQueue.global().async {
                EaglePrepareDiagnosticBridge.shared.log("bridge-worker-line")
                precondition(getbmhash(in: directory.path) == hash,
                             "worker did not read the fixture boot manifest")
                worker.leave()
            }
            precondition(worker.wait(timeout: .now() + .seconds(3)) == .success,
                         "Prepare worker diagnostics blocked")
            waitForUI("bridge-worker-line", logger: logger)
            waitForUI("active boot manifest hash found", logger: logger)
            logger.stopcapture()
            // stopcapture closes Swift's FileHandle. The candidate's own
            // descriptor must still accept both worker and no-host records.
            let stoppedWorker = DispatchGroup()
            stoppedWorker.enter()
            DispatchQueue.global().async {
                EaglePrepareDiagnosticBridge.shared.log("bridge-after-stop")
                stoppedWorker.leave()
            }
            precondition(stoppedWorker.wait(timeout: .now() + .seconds(3)) == .success,
                         "Prepare bridge blocked after capture stopped")
            waitForUI("bridge-after-stop", logger: logger)
            activeLogger = nil
            callNative("native-without-host-after-stop")
            let lines = try text(current).components(separatedBy: .newlines)
            precondition(lines.filter { $0 == "bridge-worker-line" }.count == 1,
                         "Prepare bridge lost or duplicated its worker line")
            precondition(lines.filter { $0 == "(getbmhash) active boot manifest hash found: \(hash)" }.count == 1,
                         "getbmhash worker lost or duplicated its diagnostic")
            precondition(lines.filter { $0 == "bridge-after-stop" }.count == 1 &&
                         lines.filter { $0 == "(ds) native-without-host-after-stop" }.count == 1,
                         "stopcapture lost or duplicated worker/native records")
            print("PASS: real Prepare bridge and getbmhash worker persist once through stop/close and no-host logging")
            return
        }
        let logger = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.single-sink", logDirectory: directory
        )
        activeLogger = logger
        directory.path.withCString { nativeConfigure($0) }

        if ["recovered", "recovered-clear", "recovery-fault", "overflow",
            "pending-second-owner", "crash-pending"].contains(mode) {
            let pendingNotice = "Log file unavailable; diagnostics pending in memory"
            waitForNotice(pendingNotice, logger: logger)
            if mode == "overflow" {
                for index in 0..<80 {
                    callNative("queued-\(index)-" + String(repeating: "x", count: 900))
                }
                waitForNotice("Log file failed; diagnostics may be incomplete",
                              logger: logger)
                precondition(sinkUncertain() == 1, "pending memory limit was ignored")
                precondition(sinkPendingBytes() <= 65536,
                             "pending memory exceeded its fixed bound")
                try FileManager.default.removeItem(at: current)
                logger.capture()
                waitForNotice("Log file failed; diagnostics may be incomplete",
                              logger: logger)
                let emptyLog = try text(current)
                precondition(emptyLog.isEmpty,
                             "quarantined queue was written after overflow")
                logger.stopcapture()
                print("PASS: bounded pending queue quarantines overflow visibly")
                return
            }
            callNative("before-safe-recovery")
            waitForUI("before-safe-recovery", logger: logger)
            waitForNotice(pendingNotice, logger: logger)
            precondition(sinkPendingBytes() > 0,
                         "native line was neither durable nor pending")
            if mode == "crash-pending" {
                precondition(logger.filePersistenceNotice == pendingNotice,
                             "pending state was not visible before termination")
                _exit(77)
            }
            if mode == "pending-second-owner" {
                let otherDirectory = directory.appendingPathComponent("other", isDirectory: true)
                try FileManager.default.createDirectory(at: otherDirectory,
                                                        withIntermediateDirectories: true)
                let second = EagleDiagnosticLogger(
                    disableLogDividersKey: "test.diagnostic.single-sink",
                    logDirectory: otherDirectory
                )
                waitForNotice("Another logger owns the diagnostic file", logger: second)
                second.log("second-instance-line")
                second.clear()
                second.capture()
                precondition(!FileManager.default.fileExists(
                    atPath: otherDirectory.appendingPathComponent("eagle.log").path),
                    "second logger created or changed a different log")
                precondition(sinkPendingBytes() > 0,
                             "second logger consumed the first owner's pending bytes")
            }
            let victimText = try text(victim)
            precondition(victimText == "victim-content\n",
                         "initial symlink target was modified")
            if mode == "recovered-clear" {
                logger.clear()
                waitForUIRemoval("before-safe-recovery", logger: logger)
                precondition(sinkPendingBytes() == 0,
                             "clear retained diagnostics pending without a file")
                waitForNotice(pendingNotice, logger: logger)
            }
            try FileManager.default.removeItem(at: current)
            if mode == "recovery-fault" { failBeforeWrite() }
            logger.capture()
            if mode == "recovery-fault" {
                waitForNotice("Log file failed; diagnostics may be incomplete",
                              logger: logger)
                callNative("after-failed-recovery")
                waitForUI("after-failed-recovery", logger: logger)
                let emptyLog = try text(current)
                precondition(emptyLog.isEmpty,
                             "failed recovery subsequently mutated the file")
                precondition(sinkUncertain() == 1,
                             "failed recovery did not quarantine the sink")
                logger.stopcapture()
                print("PASS: full disk during recovery quarantines and reports failure")
                return
            }
            waitForNotice(nil, logger: logger)
            precondition(sinkPendingBytes() == 0, "pending lines were not drained")
            callNative("after-safe-recovery")
            waitForUI("after-safe-recovery", logger: logger)
            logger.stopcapture()
            let recoveredText = try text(current)
            let recoveredLines = recoveredText.components(separatedBy: .newlines)
            let beforeCount = recoveredLines.filter { $0 == "(ds) before-safe-recovery" }.count
            let afterCount = recoveredLines.filter { $0 == "(ds) after-safe-recovery" }.count
            precondition(beforeCount == (mode == "recovered-clear" ? 0 : 1),
                         "recovery lost or duplicated the pre-recovery line")
            precondition(afterCount == 1,
                         "recovery lost or duplicated the post-recovery line")
            if mode == "pending-second-owner" {
                precondition(!recoveredText.contains("second-instance-line"),
                             "second logger polluted the first owner's log")
            }
            let finalVictimText = try text(victim)
            precondition(finalVictimText == "victim-content\n",
                         "unsafe startup target changed during recovery")
            if mode == "recovered-clear" {
                print("PASS: clear before safe recovery discards queued lines")
            } else if mode == "pending-second-owner" {
                print("PASS: second logger cannot adopt pending diagnostics")
            } else {
                print("PASS: failed initial open reports pending and drains each native line once")
            }
            return
        }

        if mode == "crash-next-launch" {
            let nextLaunchText = try text(current)
            precondition(!nextLaunchText.contains("before-safe-recovery"),
                         "volatile queue unexpectedly survived process termination")
            print("PASS: crash discards volatile pending bytes; product needs a durable warning")
            return
        }

        if mode == "second-owner" {
            let otherDirectory = directory.appendingPathComponent("other", isDirectory: true)
            try FileManager.default.createDirectory(at: otherDirectory,
                                                    withIntermediateDirectories: true)
            let second = EagleDiagnosticLogger(
                disableLogDividersKey: "test.diagnostic.single-sink",
                logDirectory: otherDirectory
            )
            waitForNotice("Another logger owns the diagnostic file", logger: second)
            second.log("second-instance-line")
            second.clear()
            second.capture()
            logger.log("first-instance-line")
            precondition(!FileManager.default.fileExists(
                atPath: otherDirectory.appendingPathComponent("eagle.log").path),
                "second logger created or changed a different log")
            let firstText = try text(current)
            precondition(firstText.contains("first-instance-line") &&
                         !firstText.contains("second-instance-line"),
                         "a second instance wrote through the first owner's sink")
            print("PASS: second logger cannot adopt an active diagnostic sink")
            return
        }

        if mode == "replaced" {
            let retained = directory.appendingPathComponent("retained.log")
            try FileManager.default.moveItem(at: current, to: retained)
            try Data("unrelated-occupant\n".utf8).write(to: current)
            callNative("after-name-replacement")
            waitForUI("after-name-replacement", logger: logger)
            let replacementText = try text(current)
            let retainedText = try text(retained)
            precondition(replacementText == "unrelated-occupant\n",
                         "native sink wrote a replacement inode")
            precondition(retainedText.contains("(ds) after-name-replacement\n"),
                         "owned inode lost the native line")
            logger.clear()
            let afterClearReplacement = try text(current)
            precondition(afterClearReplacement == "unrelated-occupant\n",
                         "clear truncated unrelated occupant")
            callNative("after-clear")
            let afterClearRetained = try text(retained)
            precondition(afterClearRetained.contains("(ds) after-clear\n"),
                         "native writer changed inode after clear")
            print("PASS: path replacement does not split native and Swift file ownership")
            return
        }

        if mode == "hardlink" {
            let alias = directory.appendingPathComponent("alias.log")
            try FileManager.default.linkItem(at: current, to: alias)
            let before = try text(current)
            callNative("after-hardlink")
            waitForUI("after-hardlink", logger: logger)
            waitForNotice("Log file failed; diagnostics may be incomplete",
                          logger: logger)
            logger.clear()
            let currentAfter = try text(current)
            let aliasAfter = try text(alias)
            precondition(currentAfter == before && aliasAfter == before,
                         "hardlinked file changed after append or clear")
            precondition(sinkUncertain() == 1,
                         "hardlink did not quarantine the sink")
            print("PASS: late hardlink blocks native append and clear")
            return
        }

        if mode == "fault" {
            failNextWrite()
            callNative("partial-native-line")
            waitForUI("partial-native-line", logger: logger)
            waitForNotice("Log file failed; diagnostics may be incomplete", logger: logger)
            precondition(sinkUncertain() == 1, "partial write was not quarantined")
            let before = try text(current)
            callNative("must-not-append")
            logger.log("swift-must-not-append")
            waitForUI("must-not-append", logger: logger)
            logger.clear()
            precondition(logger.logs.contains(where: { $0.contains("must-not-append") }),
                         "failed clear hid a diagnostic still on screen")
            let after = try text(current)
            precondition(after == before,
                         "uncertain sink accepted another write or clear")
            print("PASS: partial write retains an uncertain sink without further mutation")
            return
        }

        logger.capture()
        waitForNotice(nil, logger: logger)
        let previous = directory.appendingPathComponent("eagle.previous.log")
        let previousText = try text(previous)
        precondition(previousText == "previous-session\n",
                     "startup rotation did not preserve the prior log")
        callNative("before-clear")
        "utils-before-clear".withCString { nativeUtils($0) }
        print("captured-stdout")
        fflush(stdout)
        fputs("captured-stderr\n", stderr)
        fflush(stderr)
        waitForUI("before-clear", logger: logger)
        waitForUI("captured-stdout", logger: logger)
        waitForUI("captured-stderr", logger: logger)
        let beforeClearLines = ["(ds) before-clear", "(utils) utils-before-clear",
                                "captured-stdout", "captured-stderr"]
        try waitForDisk(beforeClearLines, at: current)
        logger.stopcapture()
        logger.flushToDisk()
        precondition(sinkUncertain() == 0,
                     "pre-clear file synchronization failed")
        let persistedBeforeClear = try text(current).components(separatedBy: .newlines)
        precondition(beforeClearLines.allSatisfy { line in
            persistedBeforeClear.filter { $0 == line }.count == 1
        }, "stdout/stderr records were not persisted exactly once before clear")
        logger.clear()
        logger.log("swift-after-clear")
        callNative("after-clear")
        waitForUI("after-clear", logger: logger)
        logger.capture()
        callNative("after-reopen")
        waitForUI("after-reopen", logger: logger)
        logger.stopcapture()
        activeLogger = nil
        callNative("without-host")

        let disk = try text(current)
        precondition(!disk.contains("before-clear") &&
                     !disk.contains("utils-before-clear") &&
                     !disk.contains("captured-stdout") &&
                     !disk.contains("captured-stderr"), "clear left old records")
        for line in ["(ds) after-clear", "(ds) after-reopen", "(ds) without-host",
                     "swift-after-clear"] {
            precondition(disk.components(separatedBy: .newlines).filter { $0 == line }.count == 1,
                         "missing or duplicated record: \(line)")
        }

        let concurrent = DispatchGroup()
        for index in 0..<80 {
            concurrent.enter()
            DispatchQueue.global().async {
                "parallel-\(index)".withCString { nativeDS($0) }
                concurrent.leave()
            }
            if index.isMultiple(of: 8) { logger.clear() }
        }
        precondition(concurrent.wait(timeout: .now() + .seconds(5)) == .success,
                     "native writes blocked behind clear")
        callNative("final-after-concurrency")
        let finalLines = try text(current).components(separatedBy: .newlines)
        precondition(finalLines.contains("(ds) final-after-concurrency"),
                     "final record lost after concurrent clear")
        for line in finalLines where line.contains("parallel-") {
            precondition(line.hasPrefix("(ds) parallel-"),
                         "a concurrent record was torn or interleaved: \(line)")
        }
        print("PASS: one file writer across native callback, stdout, clear, stop/reopen and no host")
    }
}
