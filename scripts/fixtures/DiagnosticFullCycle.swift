import Darwin
import Foundation

@_silgen_name("fixture_native_configure")
private func nativeConfigure(_ directory: UnsafePointer<CChar>)
@_silgen_name("fixture_native_ds")
private func nativeDS(_ message: UnsafePointer<CChar>)
@_silgen_name("fixture_native_utils")
private func nativeUtils(_ message: UnsafePointer<CChar>)

private var activeLogger: EagleDiagnosticLogger?
private var callbackWritesFile = false

@_cdecl("fixture_swift_callback")
nonisolated func fixtureSwiftCallback(_ pointer: UnsafePointer<CChar>?) {
    guard let pointer else { return }
    let message = "(ds) " + String(cString: pointer)
    DispatchQueue.main.async {
        guard let activeLogger else { return }
        if callbackWritesFile {
            // The productive Prepare consumer calls globallogger.log(batch).
            activeLogger.log(message)
        } else {
            // Candidate: consume the native line for presentation without a
            // second file append. Native file write already completed.
            activeLogger.logs.append(message)
        }
    }
}

@main private enum DiagnosticFullCycle {
    static func callNative(_ message: String) {
        message.withCString { nativeDS($0) }
    }

    static func waitForUI(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(condition(), "timed out waiting for the visible log")
    }

    static func lines(_ file: URL) throws -> [String] {
        try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
    }

    static func main() throws {
        let mode = CommandLine.arguments[1]
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let current = directory.appendingPathComponent("eagle.log")
        let previous = directory.appendingPathComponent("eagle.previous.log")
        try Data("previous-session\n".utf8).write(to: current)
        let logger = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.fullcycle", logDirectory: directory
        )
        let previousText = try String(contentsOf: previous, encoding: .utf8)
        precondition(previousText.contains("previous-session"),
                     "startup rotation failed")
        activeLogger = logger
        callbackWritesFile = mode == "baseline"
        directory.path.withCString { nativeConfigure($0) }

        if mode == "late-open" {
            let original = directory.appendingPathComponent("original.log")
            try FileManager.default.moveItem(at: current, to: original)
            try Data("unrelated-occupant\n".utf8).write(to: current)
            callNative("first-native-open")
            waitForUI { logger.logs.contains { $0.contains("(ds) first-native-open") } }
            precondition(logger.logs.contains { $0.contains("(ds) first-native-open") },
                         "late native callback did not reach UI")
            let originalText = try String(contentsOf: original, encoding: .utf8)
            let newText = try String(contentsOf: current, encoding: .utf8)
            precondition(!originalText.contains("first-native-open") &&
                         newText.contains("(ds) first-native-open"),
                         "late native open did not reproduce split ownership")
            logger.clear()
            let afterClear = try String(contentsOf: current, encoding: .utf8)
            precondition(afterClear == newText,
                         "Swift clear unexpectedly controlled the native replacement")
            print("PASS: late-open real logger and native writer split despite UI-only callback")
            return
        }

        logger.capture()
        callNative("before-clear")
        "utils-before-clear".withCString { nativeUtils($0) }
        print("captured-stdout")
        fflush(stdout)
        waitForUI {
            logger.logs.contains { $0.contains("(ds) before-clear") } &&
                logger.logs.contains { $0.contains("captured-stdout") }
        }
        logger.stopcapture()
        precondition(logger.logs.contains { $0.contains("(ds) before-clear") },
                     "native callback did not reach visible logs")
        precondition(logger.logs.contains { $0.contains("captured-stdout") },
                     "stdout capture did not reach visible logs")

        logger.clear()
        callNative("after-clear")
        waitForUI { logger.logs.contains { $0.contains("(ds) after-clear") } }
        logger.capture()
        callNative("after-reopen")
        waitForUI { logger.logs.contains { $0.contains("(ds) after-reopen") } }
        logger.stopcapture()
        activeLogger = nil // Native persistence must not need a Prepare host.
        callNative("without-host")

        let disk = try lines(current)
        precondition(!disk.contains("(ds) before-clear") &&
                     !disk.contains("(utils) utils-before-clear") &&
                     !disk.contains("captured-stdout"),
                     "clear left pre-clear records")
        let expected = mode == "baseline" ? 2 : 1
        for line in ["(ds) after-clear", "(ds) after-reopen"] {
            precondition(disk.filter { $0 == line }.count == expected,
                         "unexpected file multiplicity for \(line): \(disk)")
        }
        precondition(disk.filter { $0 == "(ds) without-host" }.count == 1,
                     "native file record lost without callback host")
        print("PASS: \(mode) real logger/native lifecycle, multiplicity \(expected)")
    }
}
