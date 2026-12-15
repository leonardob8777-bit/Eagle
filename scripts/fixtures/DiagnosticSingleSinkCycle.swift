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
#if EAGLE_PRODUCT_SINK
@_silgen_name("eagle_diagnostic_sink_fail_next_install")
private nonisolated func failNextInstall()
@_silgen_name("eagle_diagnostic_sink_test_install_attempts")
private nonisolated func installAttempts() -> UInt32
@_silgen_name("eagle_diagnostic_sink_fail_snapshot_after_first_byte")
private nonisolated func failSnapshotAfterFirstByte()
@_silgen_name("eagle_diagnostic_sink_test_pause_next_snapshot")
private nonisolated func pauseNextSnapshot()
@_silgen_name("eagle_diagnostic_sink_test_wait_snapshot_pause")
private nonisolated func waitSnapshotPause()
@_silgen_name("eagle_diagnostic_sink_test_resume_snapshot")
private nonisolated func resumeSnapshot()

nonisolated private final class SnapshotResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<URL, Error>?

    func save(_ result: Result<URL, Error>) {
        lock.lock()
        stored = result
        lock.unlock()
    }

    func take() -> Result<URL, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
#endif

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
        if mode == "invalid-current-directory" {
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: false)
        } else if ["recovered", "recovered-clear", "recovery-fault", "overflow",
            "pending-second-owner", "crash-pending", "snapshot-pending"].contains(mode) {
            try Data("victim-content\n".utf8).write(to: victim)
            try FileManager.default.createSymbolicLink(at: current, withDestinationURL: victim)
        } else if mode != "crash-next-launch" && mode != "startup-absent-swapped" {
            try Data("previous-session\n".utf8).write(to: current)
        }
        if mode == "invalid-current-permission" {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o400], ofItemAtPath: current.path
            )
        }
        if mode == "invalid-current-directory" || mode == "invalid-current-permission" ||
           mode == "shared-writers" {
            try Data("legacy-evidence\n".utf8).write(
                to: directory.appendingPathComponent("lara.log")
            )
        }
        #if EAGLE_PRODUCT_SINK
        if mode == "startup-present-swapped" || mode == "startup-absent-swapped" {
            EagleDiagnosticLogger.testBeforeStartupLogOpen = {
                let retained = directory.appendingPathComponent("retained-before-open.log")
                if mode == "startup-present-swapped" {
                    try! FileManager.default.moveItem(at: current, to: retained)
                }
                try! Data("unrelated-occupant\n".utf8).write(to: current)
            }
        }
        if mode == "install-retry" || mode == "install-retry-replaced" ||
           mode == "install-retry-bounded" {
            directory.path.withCString { nativeConfigure($0) }
            callNative("queued-install-retry")
            failNextInstall()
        }
        if mode == "shared-writers" {
            directory.path.withCString { nativeConfigure($0) }
            callNative("queued-before-swift")
            "queued-utils-before-swift".withCString { nativeUtils($0) }
        }
        #endif
        if mode == "pre-owner" {
            directory.path.withCString { nativeConfigure($0) }
            callNative("queued-before-owner")
            precondition(sinkPendingBytes() > 0,
                         "native diagnostic was lost before logger initialization")
        }
        if mode == "bridge" {
            // Exercise the real Prepare bridge and getbmhash worker route
            // against the projected single owner, without device access.
            let logger = globallogger
            activeLogger = logger
            logger.capture()
            waitForNotice(nil, logger: logger)
            let ownedHandle = Mirror(reflecting: logger).descendant("logfilehandle") as? FileHandle
            precondition(ownedHandle != nil, "logger did not retain its file owner")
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
            let retainedHandle = Mirror(reflecting: logger).descendant("logfilehandle") as? FileHandle
            precondition(retainedHandle === ownedHandle &&
                         fcntl(retainedHandle!.fileDescriptor, F_GETFD) >= 0,
                         "stopcapture closed or replaced the process file owner")
            // Stopping capture cannot close the process-owned diagnostic file.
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
            print("PASS: real Prepare bridge and getbmhash worker persist once through stop and no-host logging")
            return
        }
        let logger = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.single-sink", logDirectory: directory
        )
        #if EAGLE_PRODUCT_SINK
        EagleDiagnosticLogger.testBeforeStartupLogOpen = nil
        #endif
        activeLogger = logger
        directory.path.withCString { nativeConfigure($0) }

        #if EAGLE_PRODUCT_SINK
        if mode == "invalid-current-directory" || mode == "invalid-current-permission" {
            callNative("native-must-not-fallback")
            logger.log("Swift must not fall back")
            precondition(!logger.clearWithResult(), "invalid current allowed clear")
            logger.flushToDisk()
            waitForNotice("Log file unavailable; diagnostics pending in memory", logger: logger)
            let legacyText = try text(directory.appendingPathComponent("lara.log"))
            precondition(legacyText == "legacy-evidence\n", "invalid current modified legacy history")
            if mode == "invalid-current-directory" {
                var status = stat()
                precondition(Darwin.lstat(current.path, &status) == 0 &&
                             status.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                             "invalid directory was replaced")
            } else {
                let currentText = try text(current)
                precondition(currentText == "previous-session\n",
                             "unwritable current was modified")
            }
            print("PASS: invalid current cannot redirect native or Swift diagnostics to history")
            return
        }
        if mode == "shared-writers" {
            logger.capture()
            waitForNotice(nil, logger: logger)
            let previousText = try text(directory.appendingPathComponent("eagle.previous.log"))
            precondition(previousText == "previous-session\n", "shared writers lost history")
            logger.log("swift-between-native")
            callNative("native-after-swift")
            "utils-after-swift".withCString { nativeUtils($0) }
            print("shared-captured-stdout")
            fflush(stdout)
            fputs("shared-captured-stderr\n", stderr)
            fflush(stderr)
            waitForUI("shared-captured-stdout", logger: logger)
            waitForUI("shared-captured-stderr", logger: logger)
            logger.stopcapture()
            logger.flushToDisk()
            let beforeClear = try text(current).components(separatedBy: .newlines)
            for line in ["(ds) queued-before-swift", "(utils) queued-utils-before-swift",
                         "swift-between-native", "(ds) native-after-swift",
                         "(utils) utils-after-swift", "shared-captured-stdout",
                         "shared-captured-stderr"] {
                precondition(beforeClear.filter { $0 == line }.count == 1,
                             "shared writer lost or duplicated: \(line)")
            }
            let legacyText = try text(directory.appendingPathComponent("lara.log"))
            precondition(legacyText == "legacy-evidence\n", "shared writers modified legacy history")
            precondition(logger.clearWithResult(), "shared writer clear failed")
            callNative("after-shared-clear")
            let afterClear = try text(current)
            precondition(afterClear == "(ds) after-shared-clear\n",
                         "shared clear left old records or split file ownership")
            print("PASS: production Swift, native and capture writers share one sink across clear")
            return
        }
        if mode == "startup-present-swapped" || mode == "startup-absent-swapped" {
            waitForNotice("Log file unavailable; diagnostics pending in memory", logger: logger)
            logger.capture()
            logger.stopcapture()
            let currentText = try text(current)
            precondition(currentText == "unrelated-occupant\n",
                         "startup adopted or truncated an unrelated pathname")
            if mode == "startup-present-swapped" {
                let retained = directory.appendingPathComponent("retained-before-open.log")
                let retainedText = try text(retained)
                let previousText = try text(directory.appendingPathComponent("eagle.previous.log"))
                precondition(retainedText == "previous-session\n",
                             "startup changed the inode it read before replacement")
                precondition(previousText == "previous-session\n", "startup lost the preserved session")
            } else {
                precondition(!FileManager.default.fileExists(
                    atPath: directory.appendingPathComponent("eagle.previous.log").path
                ), "absent startup created false history")
            }
            precondition(sinkPendingBytes() > 0,
                         "failed startup silently dropped the session marker")
            print("PASS: startup pathname swap rejects unrelated inode before truncate or append")
            return
        }
        if mode == "install-retry" || mode == "install-retry-replaced" ||
           mode == "install-retry-bounded" {
            waitForNotice("Log file unavailable; diagnostics pending in memory", logger: logger)
            let retainedHandle = Mirror(reflecting: logger).descendant("logfilehandle") as? FileHandle
            precondition(retainedHandle == nil,
                         "failed install retained the borrowed FileHandle")
            precondition(sinkPendingBytes() > 0, "failed install discarded queued diagnostics")
            if mode == "install-retry-bounded" {
                for _ in 0..<2 {
                    failNextInstall()
                    logger.capture()
                    logger.stopcapture()
                }
                precondition(installAttempts() == 3,
                             "fixture did not exercise all bounded install attempts")
                logger.capture()
                logger.stopcapture()
                precondition(installAttempts() == 3,
                             "retry limit allowed an extra install attempt")
                let currentText = try text(current)
                precondition(sinkPendingBytes() > 0 && currentText == "previous-session\n",
                             "exhausted retry mutated evidence or dropped queued lines")
                print("PASS: failed install retry stops after three attempts without mutating evidence")
                return
            }
            if mode == "install-retry-replaced" {
                let retained = directory.appendingPathComponent("retained-before-retry.log")
                try FileManager.default.moveItem(at: current, to: retained)
                try Data("unrelated-occupant\n".utf8).write(to: current)
            }
            logger.capture()
            logger.stopcapture()
            if mode == "install-retry-replaced" {
                let replacementText = try text(current)
                let retainedText = try text(directory.appendingPathComponent("retained-before-retry.log"))
                precondition(replacementText == "unrelated-occupant\n",
                             "install retry adopted an unrelated inode")
                precondition(retainedText == "previous-session\n", "install retry modified the original inode")
                waitForNotice("Log file unavailable; diagnostics pending in memory", logger: logger)
            } else {
                waitForNotice(nil, logger: logger)
                let lines = try text(current).components(separatedBy: .newlines)
                precondition(lines.filter { $0 == "(ds) queued-install-retry" }.count == 1 &&
                             lines.filter { $0.hasPrefix("Eagle started: ") }.count == 1 &&
                             !lines.contains("previous-session"),
                             "retry lost reset or duplicated queued diagnostics")
                let previousText = try text(directory.appendingPathComponent("eagle.previous.log"))
                precondition(previousText == "previous-session\n", "retry lost previous session archive")
                precondition(sinkPendingBytes() == 0, "successful retry left a pending queue")
            }
            print("PASS: failed sink install closes handle and retries only the pinned inode")
            return
        }
        #endif

        #if EAGLE_PRODUCT_SINK
        if mode.hasPrefix("snapshot-") {
            if mode == "snapshot-pending" {
                callNative("pending-snapshot")
                precondition((try? logger.makeShareSnapshot()) == nil,
                             "pending diagnostics were shared as a complete file")
                let victimText = try text(victim)
                precondition(victimText == "victim-content\n",
                             "snapshot followed an unsafe symlink")
                print("PASS: pending log cannot be shared")
                return
            }
            logger.log("snapshot-swift")
            callNative("snapshot-native")
            if mode == "snapshot-concurrent" || mode == "snapshot-replaced-during" {
                pauseNextSnapshot()
                let box = SnapshotResultBox()
                let snapshotGroup = DispatchGroup()
                snapshotGroup.enter()
                DispatchQueue.global().async {
                    box.save(Result { try logger.makeShareSnapshot() })
                    snapshotGroup.leave()
                }
                waitSnapshotPause()
                if mode == "snapshot-concurrent" {
                    let writer = DispatchGroup()
                    writer.enter()
                    DispatchQueue.global().async {
                        "while-snapshot-paused".withCString { nativeDS($0) }
                        writer.leave()
                    }
                    precondition(writer.wait(timeout: .now() + .seconds(1)) == .success,
                                 "native writer waited behind snapshot copy")
                    precondition(!logger.clearWithResult(),
                                 "clear raced a snapshot and erased its prefix")
                } else {
                    let retained = directory.appendingPathComponent("retained.log")
                    try FileManager.default.moveItem(at: current, to: retained)
                    try Data("unrelated-occupant\n".utf8).write(to: current)
                }
                resumeSnapshot()
                precondition(snapshotGroup.wait(timeout: .now() + .seconds(5)) == .success,
                             "snapshot did not finish after resuming")
                guard let result = box.take() else { preconditionFailure("missing snapshot result") }
                if mode == "snapshot-replaced-during" {
                    precondition((try? result.get()) == nil,
                                 "snapshot shared a path replaced while copying")
                    print("PASS: name replacement during snapshot rejects the export")
                    return
                }
                let exported = try result.get()
                let snapshotText = try text(exported)
                let currentText = try text(current)
                precondition(snapshotText.contains("(ds) snapshot-native\n") &&
                             !snapshotText.contains("while-snapshot-paused") &&
                             currentText.contains("(ds) while-snapshot-paused\n"),
                             "concurrent append changed the fixed snapshot prefix")
                try FileManager.default.removeItem(at: exported.deletingLastPathComponent())
                print("PASS: native append stays responsive; concurrent clear rejects while snapshot copies")
                return
            }
            if mode == "snapshot-replaced" || mode == "snapshot-symlink" ||
               mode == "snapshot-fifo" {
                let retained = directory.appendingPathComponent("retained.log")
                try FileManager.default.moveItem(at: current, to: retained)
                if mode == "snapshot-replaced" {
                    try Data("unrelated-occupant\n".utf8).write(to: current)
                } else if mode == "snapshot-symlink" {
                    try FileManager.default.createSymbolicLink(
                        at: current, withDestinationURL: retained
                    )
                } else {
                    precondition(Darwin.mkfifo(current.path, 0o600) == 0)
                }
                precondition((try? logger.makeShareSnapshot()) == nil,
                             "snapshot shared a replacement pathname")
                let oldText = try text(retained)
                precondition(oldText.contains("(ds) snapshot-native\n"),
                             "snapshot failure changed the owned inode")
                print("PASS: replacement path cannot substitute a diagnostic export")
                return
            }
            if mode == "snapshot-hardlink" {
                try FileManager.default.linkItem(
                    at: current, to: directory.appendingPathComponent("alias.log")
                )
                precondition((try? logger.makeShareSnapshot()) == nil,
                             "snapshot accepted a multiply linked inode")
                print("PASS: hardlinked diagnostic file cannot be shared")
                return
            }
            if mode == "snapshot-large" {
                let fd = Darwin.open(current.path, O_WRONLY | O_NOFOLLOW)
                precondition(fd >= 0 && Darwin.ftruncate(fd, 65 * 1024 * 1024) == 0)
                _ = Darwin.close(fd)
                precondition((try? logger.makeShareSnapshot()) == nil,
                             "oversize diagnostic file bypassed the export limit")
                print("PASS: oversized diagnostic snapshot is rejected")
                return
            }
            if mode == "snapshot-fault" {
                let previousExports = Set(try FileManager.default.contentsOfDirectory(
                    at: FileManager.default.temporaryDirectory,
                    includingPropertiesForKeys: nil
                ).filter { $0.lastPathComponent.hasPrefix("EagleLogExport-") })
                failSnapshotAfterFirstByte()
                precondition((try? logger.makeShareSnapshot()) == nil,
                             "partial snapshot was shared")
                let leftovers = try FileManager.default.contentsOfDirectory(
                    at: FileManager.default.temporaryDirectory,
                    includingPropertiesForKeys: nil
                ).filter { $0.lastPathComponent.hasPrefix("EagleLogExport-") }
                precondition(Set(leftovers) == previousExports,
                             "partial snapshot file was not removed")
                print("PASS: partial destination write removes the export")
                return
            }
            let exported = try logger.makeShareSnapshot()
            let snapshot = try text(exported)
            precondition(snapshot.contains("snapshot-swift\n") &&
                         snapshot.contains("(ds) snapshot-native\n"),
                         "snapshot lost a Swift or native record")
            logger.clear()
            let snapshotAfterClear = try text(exported)
            precondition(snapshotAfterClear == snapshot,
                         "clear changed an already prepared share snapshot")
            try FileManager.default.removeItem(at: exported.deletingLastPathComponent())
            print("PASS: immutable share snapshot survives later log clear")
            return
        }
        #endif

        if mode == "pre-owner" {
            let previous = try text(directory.appendingPathComponent("eagle.previous.log"))
            let currentText = try text(current)
            precondition(previous == "previous-session\n",
                         "startup rotation lost the preceding session")
            precondition(currentText.components(separatedBy: .newlines)
                .filter { $0 == "(ds) queued-before-owner" }.count == 1,
                         "rotation lost or duplicated the pre-owner native diagnostic")
            precondition(sinkPendingBytes() == 0,
                         "pre-owner queue was not drained")
            print("PASS: startup rotation preserves a native line queued before the owner")
            return
        }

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
                #if EAGLE_PRODUCT_SINK
                precondition(!FileManager.default.fileExists(atPath: current.path),
                             "quarantined sink created a new log pathname")
                #else
                let emptyLog = try text(current)
                precondition(emptyLog.isEmpty,
                             "quarantined queue was written after overflow")
                #endif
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
                #if EAGLE_PRODUCT_SINK
                precondition(!logger.clearWithResult(),
                             "clear without an owned file reported complete success")
                precondition(sinkPendingBytes() > 0,
                             "failed clear discarded native diagnostics pending in memory")
                precondition(logger.logs.contains(where: { $0.contains("before-safe-recovery") }),
                             "failed clear hid the only visible diagnostic")
                #else
                logger.clear()
                waitForUIRemoval("before-safe-recovery", logger: logger)
                precondition(sinkPendingBytes() == 0,
                             "clear retained diagnostics pending without a file")
                waitForNotice(pendingNotice, logger: logger)
                #endif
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
            #if EAGLE_PRODUCT_SINK
            let expectedBeforeCount = 1
            #else
            let expectedBeforeCount = mode == "recovered-clear" ? 0 : 1
            #endif
            precondition(beforeCount == expectedBeforeCount,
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
                #if EAGLE_PRODUCT_SINK
                print("PASS: failed clear without a file preserves visible and pending diagnostics")
                #else
                print("PASS: clear before safe recovery discards queued lines")
                #endif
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

        if mode == "replaced" || mode == "replaced-state" {
            let retained = directory.appendingPathComponent("retained.log")
            try FileManager.default.moveItem(at: current, to: retained)
            try Data("unrelated-occupant\n".utf8).write(to: current)
            #if EAGLE_PRODUCT_SINK
            if mode == "replaced-state" {
                logger.refreshFilePersistenceNotice()
                waitForNotice("Log filename changed; diagnostics remain in the original file",
                              logger: logger)
                precondition(!logger.clearWithResult(),
                             "clear accepted a replaced pathname before native append")
            }
            #endif
            callNative("after-name-replacement")
            waitForUI("after-name-replacement", logger: logger)
            let replacementText = try text(current)
            let retainedText = try text(retained)
            precondition(replacementText == "unrelated-occupant\n",
                         "native sink wrote a replacement inode")
            #if EAGLE_PRODUCT_SINK
            precondition(!retainedText.contains("after-name-replacement"),
                         "native writer appended to an orphaned inode")
            waitForNotice("Log file failed; diagnostics may be incomplete", logger: logger)
            #else
            precondition(retainedText.contains("(ds) after-name-replacement\n"),
                         "owned inode lost the native line")
            #endif
            #if EAGLE_PRODUCT_SINK
            precondition(!logger.clearWithResult(),
                         "clear reported success after the log filename changed")
            #else
            logger.clear()
            #endif
            let afterClearReplacement = try text(current)
            precondition(afterClearReplacement == "unrelated-occupant\n",
                         "clear truncated unrelated occupant")
            callNative("after-clear")
            let afterClearRetained = try text(retained)
            #if EAGLE_PRODUCT_SINK
            precondition(afterClearRetained == retainedText,
                         "quarantined writer changed the original inode")
            #else
            precondition(afterClearRetained.contains("(ds) after-clear\n"),
                         "native writer changed inode after clear")
            #endif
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
