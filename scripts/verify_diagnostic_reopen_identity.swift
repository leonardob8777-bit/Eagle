import Foundation
import Darwin

@main private enum DiagnosticReopenIdentityChecks {
    static func makeDirectory(_ root: URL, _ name: String) throws -> URL {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    static func text(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    static func identity(_ url: URL) -> (dev_t, ino_t) {
        var info = stat()
        precondition(url.path.withCString { Darwin.lstat($0, &info) } == 0,
                     "fixture log path is missing")
        return (info.st_dev, info.st_ino)
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let mode = CommandLine.arguments[2]
        let manager = FileManager.default

        switch mode {
        case "normal":
        let normal = try makeDirectory(root, "normal")
        let normalLog = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.reopen", logDirectory: normal
        )
        normalLog.capture()
        normalLog.stopcapture()
        let originalIdentity = identity(normal.appendingPathComponent("eagle.log"))
        normalLog.capture()
        normalLog.log("normal-reopen")
        normalLog.flushToDisk()
        let reopenedText = try text(normal.appendingPathComponent("eagle.log"))
        precondition(reopenedText.contains("normal-reopen\n"),
                     "same-inode reopen lost a record")
        let worker = DispatchGroup()
        worker.enter()
        DispatchQueue.global().async {
            normalLog.log("worker-while-main-blocked")
            worker.leave()
        }
        precondition(worker.wait(timeout: .now() + .seconds(2)) == .success,
                     "worker file write waited on a blocked MainActor")
        let concurrent = DispatchGroup()
        for index in 0..<80 {
            concurrent.enter()
            DispatchQueue.global().async {
                normalLog.log("parallel-\(index)")
                concurrent.leave()
            }
            if index.isMultiple(of: 9) { normalLog.clear() }
        }
        precondition(concurrent.wait(timeout: .now() + .seconds(5)) == .success,
                     "concurrent clear and append did not finish")
        normalLog.log("final-after-clear")
        normalLog.flushToDisk()
        normalLog.stopcapture()
        let normalText = try text(normal.appendingPathComponent("eagle.log"))
        precondition(normalText.hasSuffix("final-after-clear\n"),
                     "concurrent clear and append lost the final record")
        let reopenedIdentity = identity(normal.appendingPathComponent("eagle.log"))
        precondition(originalIdentity == reopenedIdentity,
                     "same-name reopen changed the log inode")

        case "rotated":
        let rotated = try makeDirectory(root, "rotated")
        let rotatedCurrent = rotated.appendingPathComponent("eagle.log")
        try Data("prior session\n".utf8).write(to: rotatedCurrent)
        let rotatedLog = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.reopen", logDirectory: rotated
        )
        let priorText = try text(rotated.appendingPathComponent("eagle.previous.log"))
        precondition(priorText ==
                     "prior session\n", "startup did not preserve the previous session")
        rotatedLog.capture()
        rotatedLog.stopcapture()
        rotatedLog.capture()
        rotatedLog.log("after-rotation-reopen")
        rotatedLog.flushToDisk()
        rotatedLog.stopcapture()
        let afterRotationText = try text(rotatedCurrent)
        precondition(afterRotationText.contains("after-rotation-reopen\n"),
                     "startup rotation blocked capture reopen")

        case "replaced":
        let replaced = try makeDirectory(root, "replaced")
        let logger = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.reopen", logDirectory: replaced
        )
        let visible = replaced.appendingPathComponent("eagle.log")
        let original = replaced.appendingPathComponent("original.log")
        logger.capture()
        logger.log("owned-before-stop")
        logger.flushToDisk()
        logger.stopcapture()
        try manager.moveItem(at: visible, to: original)
        try Data("unrelated occupant\n".utf8).write(to: visible)

        logger.clear()
        logger.capture()
        logger.log("must-not-enter-occupant")
        logger.flushToDisk()
        logger.stopcapture()

        let visibleText = try text(visible)
        precondition(visibleText == "unrelated occupant\n",
                     "stop/reopen adopted or truncated a replaced log pathname")
        let retained = try text(original)
        precondition(retained.contains("owned-before-stop\n") &&
                     !retained.contains("must-not-enter-occupant"),
                     "the retained original changed after stop")
        try manager.removeItem(at: visible)
        try manager.moveItem(at: original, to: visible)
        logger.capture()
        logger.log("restored-own-inode")
        logger.flushToDisk()
        logger.stopcapture()
        let restoredText = try text(visible)
        // A path replacement quarantines the process sink. Restoring the old
        // name later cannot prove no intervening writer touched that inode.
        precondition(restoredText == retained &&
                     !restoredText.contains("restored-own-inode\n"),
                     "a quarantined sink resumed writing after pathname restoration")

        case "recovered":
        let recovered = try makeDirectory(root, "recovered")
        let recoveredCurrent = recovered.appendingPathComponent("eagle.log")
        let unrelated = recovered.appendingPathComponent("unrelated.txt")
        try Data("unrelated target\n".utf8).write(to: unrelated)
        try manager.createSymbolicLink(at: recoveredCurrent, withDestinationURL: unrelated)
        let recoveredLog = EagleDiagnosticLogger(
            disableLogDividersKey: "test.diagnostic.reopen", logDirectory: recovered
        )
        try manager.removeItem(at: recoveredCurrent)
        try Data("late regular occupant\n".utf8).write(to: recoveredCurrent)
        recoveredLog.capture()
        recoveredLog.clear()
        recoveredLog.log("must-not-enter-late-occupant")
        recoveredLog.flushToDisk()
        recoveredLog.stopcapture()
        let lateOccupantText = try text(recoveredCurrent)
        precondition(lateOccupantText == "late regular occupant\n",
                     "recovery adopted a regular file that appeared after startup")
        try manager.removeItem(at: recoveredCurrent)
        recoveredLog.capture()
        recoveredLog.log("first-safe-open")
        recoveredLog.flushToDisk()
        recoveredLog.stopcapture()
        let firstRecoveredText = try text(recoveredCurrent)
        precondition(firstRecoveredText.contains("first-safe-open\n"),
                     "initial open failure prevented safe later recovery")
        let unrelatedText = try text(unrelated)
        precondition(unrelatedText == "unrelated target\n",
                     "initial symlink occupant was modified")
        let recoveredOriginal = recovered.appendingPathComponent("recovered-original.log")
        try manager.moveItem(at: recoveredCurrent, to: recoveredOriginal)
        try Data("new unrelated occupant\n".utf8).write(to: recoveredCurrent)
        recoveredLog.capture()
        recoveredLog.clear()
        recoveredLog.log("must-not-enter-new-occupant")
        recoveredLog.flushToDisk()
        recoveredLog.stopcapture()
        let replacementText = try text(recoveredCurrent)
        precondition(replacementText == "new unrelated occupant\n",
                     "a recovered logger adopted the next pathname occupant")
        default:
            preconditionFailure("unknown diagnostic reopen mode")
        }
        print("PASS: diagnostic reopen \(mode)")
    }
}
