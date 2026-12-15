import Foundation

@MainActor
@main
private enum PrepareActorBoundaryChecks {
    private static func drain() async {
        for _ in 0..<2 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    private static func fileText(_ directory: URL) throws -> String {
        try String(contentsOf: directory.appendingPathComponent("eagle.log"), encoding: .utf8)
    }

    private static func workerLog(_ message: String) {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            EaglePrepareDiagnosticBridge.shared.log(message)
            done.signal()
        }
        precondition(done.wait(timeout: .now() + 5) == .success, "Worker did not return")
    }

    static func main() async throws {
        let mode = CommandLine.arguments[1]
        if mode == "bootstrap" {
            // Do not reference globallogger: the early worker must report its
            // missing installation without creating a MainActor object.
            EaglePrepareDiagnosticBridge.shared.log("before installation")
            print("BOOTSTRAP_RETURNED")
            return
        }

        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let logger = EagleDiagnosticLogger(
            disableLogDividersKey: "test.prepare.actor.dividers", logDirectory: directory
        )
        EaglePrepareDiagnosticBridge.shared.install(logger)
        logger.clear()
        await drain()

        if mode == "worker" {
            workerLog("from worker")
            let file = try fileText(directory)
            precondition(file == "from worker\n",
                         "The worker returned before the file append")
            precondition(logger.logs.isEmpty, "UI changed while MainActor was blocked")
            await drain()
            precondition(logger.logs == ["from worker"], "MainActor delivery changed")
            print("PASS: checked worker writes before return and delivers UI once")
            return
        }

        precondition(mode == "orders")
        workerLog("before clear")
        logger.clear()
        await drain()
        let afterFirstClear = try fileText(directory)
        precondition(afterFirstClear.isEmpty && logger.logs.isEmpty,
                     "log then clear diverged between file and UI")

        logger.clear()
        workerLog("after clear")
        let afterSecondClear = try fileText(directory)
        precondition(afterSecondClear == "after clear\n")
        await drain()
        precondition(logger.logs == ["after clear"],
                     "clear then log diverged between file and UI")

        // Race the two operations. Either lock acquisition order is valid,
        // but the file and visible list must describe the same final state.
        for index in 0..<150 {
            logger.clear()
            await drain()
            let message = "race \(index)"
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                EaglePrepareDiagnosticBridge.shared.log(message)
                done.signal()
            }
            logger.clear()
            precondition(done.wait(timeout: .now() + 5) == .success)
            await drain()
            let file = try fileText(directory)
            let cleared = file.isEmpty && logger.logs.isEmpty
            let retained = file == message + "\n" && logger.logs == [message]
            precondition(cleared || retained,
                         "Concurrent clear/log diverged at iteration \(index): \(file)")
        }
        print("PASS: log/clear orders and 150 concurrent file/UI outcomes agree")
    }
}
