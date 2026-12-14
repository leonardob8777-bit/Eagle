import Darwin
import Foundation

nonisolated private func require(_ condition: @autoclosure () -> Bool,
                                 _ message: String) {
    if !condition() { fatalError(message) }
}

private func lines(_ url: URL) -> [String] {
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").map(String.init)
}

private func checkConcurrentAppendAndClear(_ root: URL) {
    guard let sink = EagleDiagnosticSingleSinkCandidate(directory: root) else {
        fatalError("directory open failed")
    }
    let file = root.appendingPathComponent("eagle.log")
    require(sink.open() == .ready, "first open failed")
    DispatchQueue.concurrentPerform(iterations: 4) { worker in
        for index in 0..<100 {
            guard case .written = sink.append("worker-\(worker)-\(index)") else {
                fatalError("concurrent append failed")
            }
        }
    }
    let first = sink.drainForPresentation()
    require(first.count == 400 && sink.drainForPresentation().isEmpty,
            "UI delivery duplicated or lost records")
    require(lines(file) == first.map(\.message), "file and UI order differ")
    require(Set(first.map(\.sequence)).count == 400, "sequence repeated")

    // The main thread deliberately waits while a worker completes its disk
    // write. The UI can drain the committed event after that wait.
    let backgroundDone = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        require(sink.append("main-was-busy") == .written(401),
                "background write did not complete")
        backgroundDone.signal()
    }
    require(backgroundDone.wait(timeout: .now() + 3) == .success,
            "sink waited for main-thread presentation")
    require(sink.drainForPresentation().map(\.message) == ["main-was-busy"],
            "background event was not delivered once")

    DispatchQueue.concurrentPerform(iterations: 5) { worker in
        if worker == 4 {
            require(sink.clear() == .ready, "clear failed")
        } else {
            for index in 0..<50 {
                guard case .written = sink.append("race-\(worker)-\(index)") else {
                    fatalError("append failed during clear")
                }
            }
        }
    }
    let afterClear = sink.drainForPresentation()
    require(lines(file) == afterClear.map(\.message),
            "append/clear lost order or presented a removed line")
    require(sink.sync() == .ready, "sync failed")
    print("PASS: one locked file/queue, concurrent append and clear")
}

private func checkStopAndReplacement(_ root: URL) throws {
    guard let sink = EagleDiagnosticSingleSinkCandidate(directory: root) else {
        fatalError("directory open failed")
    }
    let current = root.appendingPathComponent("eagle.log")
    let moved = root.appendingPathComponent("retained.log")
    let foreign = root.appendingPathComponent("foreign.log")
    require(sink.open() == .ready, "first open failed")
    require(sink.append("owned") == .written(1), "initial append failed")
    try FileManager.default.moveItem(at: current, to: moved)
    try "FOREIGN\n".write(to: current, atomically: false, encoding: .utf8)
    require(sink.append("must not split") == .pathChanged,
            "replacement was not rejected while descriptor retained")
    require(lines(current) == ["FOREIGN"] && lines(moved) == ["owned"],
            "replacement was modified")
    require(sink.clear() == .pathChanged, "clear changed a foreign pathname")
    require(sink.stop() == .ready, "stop failed")
    require(sink.append("inactive") == .inactive, "stopped file accepted a line")
    require(sink.open() == .pathChanged, "reopen adopted a foreign inode")
    try FileManager.default.moveItem(at: current, to: foreign)
    try FileManager.default.moveItem(at: moved, to: current)
    require(sink.open() == .ready, "original inode did not reopen")
    require(sink.append("resumed") == .written(2), "reopened append failed")
    require(lines(current) == ["owned", "resumed"], "reopen changed history")
    require(lines(foreign) == ["FOREIGN"], "foreign inode changed")
    print("PASS: stop/reopen preserves inode and rejects pathname replacement")
}

private func checkDirectoryReplacement(_ root: URL) throws {
    let fm = FileManager.default
    let currentDirectory = root.appendingPathComponent("current")
    let movedDirectory = root.appendingPathComponent("retained")
    let foreignDirectory = root.appendingPathComponent("foreign")
    try fm.createDirectory(at: currentDirectory, withIntermediateDirectories: false)
    let sink = EagleDiagnosticSingleSinkCandidate(directory: currentDirectory)!
    require(sink.open() == .ready, "directory fixture did not open")
    require(sink.append("owned") == .written(1), "directory fixture did not write")
    try fm.moveItem(at: currentDirectory, to: movedDirectory)
    try fm.createDirectory(at: currentDirectory, withIntermediateDirectories: false)
    try "FOREIGN\n".write(to: currentDirectory.appendingPathComponent("eagle.log"),
                           atomically: false, encoding: .utf8)
    require(sink.append("must not reach moved directory") == .pathChanged,
            "parent-directory replacement was accepted")
    require(lines(movedDirectory.appendingPathComponent("eagle.log")) == ["owned"] &&
            lines(currentDirectory.appendingPathComponent("eagle.log")) == ["FOREIGN"],
            "directory replacement modified either history")
    require(sink.stop() == .ready, "directory fixture stop failed")
    require(sink.open() == .pathChanged, "reopen adopted a new parent directory")
    try fm.moveItem(at: currentDirectory, to: foreignDirectory)
    try fm.moveItem(at: movedDirectory, to: currentDirectory)
    require(sink.open() == .ready, "original parent directory did not reopen")
    require(sink.append("resumed") == .written(2), "restored directory did not write")
    require(lines(currentDirectory.appendingPathComponent("eagle.log")) ==
            ["owned", "resumed"], "restored directory changed history")
    print("PASS: parent directory replacement cannot redirect the sink")
}

private func checkUnsafePaths(_ root: URL) throws {
    let fm = FileManager.default
    let victim = root.appendingPathComponent("victim")
    try "VICTIM\n".write(to: victim, atomically: false, encoding: .utf8)

    let symlinkDir = root.appendingPathComponent("symlink")
    try fm.createDirectory(at: symlinkDir, withIntermediateDirectories: false)
    try fm.createSymbolicLink(at: symlinkDir.appendingPathComponent("eagle.log"),
                              withDestinationURL: victim)
    let symlinkSink = EagleDiagnosticSingleSinkCandidate(directory: symlinkDir)!
    require(symlinkSink.open() == .unsafePath, "symlink accepted")

    let hardlinkDir = root.appendingPathComponent("hardlink")
    try fm.createDirectory(at: hardlinkDir, withIntermediateDirectories: false)
    let hardlink = hardlinkDir.appendingPathComponent("eagle.log")
    require(Darwin.link(victim.path, hardlink.path) == 0, "hardlink fixture failed")
    let hardlinkSink = EagleDiagnosticSingleSinkCandidate(directory: hardlinkDir)!
    require(hardlinkSink.open() == .unsafePath, "hardlink accepted")

    let fifoDir = root.appendingPathComponent("fifo")
    try fm.createDirectory(at: fifoDir, withIntermediateDirectories: false)
    let fifo = fifoDir.appendingPathComponent("eagle.log")
    require(Darwin.mkfifo(fifo.path, mode_t(S_IRUSR | S_IWUSR)) == 0,
            "FIFO fixture failed")
    let fifoSink = EagleDiagnosticSingleSinkCandidate(directory: fifoDir)!
    require(fifoSink.open() == .unsafePath, "FIFO accepted")

    let linkedLaterDir = root.appendingPathComponent("linked-later")
    try fm.createDirectory(at: linkedLaterDir, withIntermediateDirectories: false)
    let linkedLater = linkedLaterDir.appendingPathComponent("eagle.log")
    let linkedLaterSink = EagleDiagnosticSingleSinkCandidate(directory: linkedLaterDir)!
    require(linkedLaterSink.open() == .ready, "owned file did not open")
    let extraLink = linkedLaterDir.appendingPathComponent("extra-link")
    require(Darwin.link(linkedLater.path, extraLink.path) == 0,
            "post-open hardlink fixture failed")
    require(linkedLaterSink.append("forbidden") == .pathChanged,
            "post-open hardlink was not rejected")
    try fm.removeItem(at: extraLink)
    require(linkedLaterSink.append("safe-again") == .written(1),
            "post-open hardlink release did not recover")
    require(lines(linkedLater) == ["safe-again"], "post-open hardlink modified log")
    require(lines(victim) == ["VICTIM"], "victim changed")
    print("PASS: symlink, hardlink, post-open link and FIFO rejected without touching victim")
}

nonisolated private final class PartialWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private let interruptedAfterPrefix: Bool

    init(interruptedAfterPrefix: Bool = false) {
        self.interruptedAfterPrefix = interruptedAfterPrefix
    }

    func write(_ descriptor: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        if calls == 1 { return Darwin.write(descriptor, bytes, min(3, count)) }
        errno = interruptedAfterPrefix ? EINTR : EIO
        return -1
    }
}

private func checkWriteFailures(_ root: URL) throws {
    let fm = FileManager.default
    let clean = root.appendingPathComponent("clean")
    let partial = root.appendingPathComponent("partial")
    let interrupted = root.appendingPathComponent("interrupted")
    let partialInterrupted = root.appendingPathComponent("partial-interrupted")
    let invalidCount = root.appendingPathComponent("invalid-count")
    for directory in [clean, partial, interrupted, partialInterrupted,
                      invalidCount] {
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    let cleanSink = EagleDiagnosticSingleSinkCandidate(directory: clean,
        writeChunk: { _, _, _ in errno = ENOSPC; return -1 })!
    require(cleanSink.open() == .ready, "clean-failure file did not open")
    require(cleanSink.append("no-space") == .io(ENOSPC),
            "clean write failure was misclassified")
    require(lines(clean.appendingPathComponent("eagle.log")).isEmpty &&
            cleanSink.drainForPresentation().isEmpty,
            "clean failure reached file or UI")

    let writer = PartialWriter()
    let partialSink = EagleDiagnosticSingleSinkCandidate(directory: partial,
        writeChunk: { writer.write($0, $1, $2) })!
    require(partialSink.open() == .ready, "partial-failure file did not open")
    require(partialSink.append("partial") == .uncertainWrite(3, EIO),
            "partial write was presented as a clean failure")
    require(partialSink.append("no-blind-retry") == .writeUncertain,
            "partial write allowed a blind second append")
    let data = try Data(contentsOf: partial.appendingPathComponent("eagle.log"))
    require(String(data: data, encoding: .utf8) == "par" &&
            partialSink.drainForPresentation().isEmpty,
            "partial bytes were hidden or delivered as a complete line")

    let interruptedSink = EagleDiagnosticSingleSinkCandidate(directory: interrupted,
        writeChunk: { _, _, _ in errno = EINTR; return -1 })!
    require(interruptedSink.open() == .ready, "interrupted fixture did not open")
    require(interruptedSink.append("bounded") == .io(EINTR) &&
            interruptedSink.drainForPresentation().isEmpty,
            "repeated EINTR was not bounded")

    let partialInterruptWriter = PartialWriter(interruptedAfterPrefix: true)
    let partialInterruptedSink = EagleDiagnosticSingleSinkCandidate(
        directory: partialInterrupted,
        writeChunk: { partialInterruptWriter.write($0, $1, $2) })!
    require(partialInterruptedSink.open() == .ready,
            "partial-interrupted fixture did not open")
    require(partialInterruptedSink.append("partial") == .uncertainWrite(3, EINTR),
            "partial write followed by repeated EINTR was not uncertain")
    require(partialInterruptedSink.append("no-blind-retry") == .writeUncertain,
            "partial EINTR did not quarantine subsequent append")
    let partialInterruptedText = try String(
        contentsOf: partialInterrupted.appendingPathComponent("eagle.log"),
        encoding: .utf8
    )
    require(partialInterruptedText == "par", "partial EINTR changed bytes")

    let invalidCountSink = EagleDiagnosticSingleSinkCandidate(directory: invalidCount,
        writeChunk: { _, _, count in count + 1 })!
    require(invalidCountSink.open() == .ready, "invalid-count fixture did not open")
    require(invalidCountSink.append("invalid") == .uncertainWrite(0, EPROTO),
            "invalid transport count was accepted")
    require(invalidCountSink.append("no-blind-retry") == .writeUncertain,
            "invalid count did not quarantine subsequent append")
    print("PASS: clean, partial, interrupted and invalid-count errors stay distinct and bounded")
}

@main private enum CheckSingleSink {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let concurrent = root.appendingPathComponent("concurrent")
        let replacement = root.appendingPathComponent("replacement")
        let unsafe = root.appendingPathComponent("unsafe")
        let failures = root.appendingPathComponent("failures")
        let parentReplacement = root.appendingPathComponent("parent-replacement")
        for directory in [concurrent, replacement, unsafe, failures,
                          parentReplacement] {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: false)
        }
        checkConcurrentAppendAndClear(concurrent)
        try checkStopAndReplacement(replacement)
        try checkDirectoryReplacement(parentReplacement)
        try checkUnsafePaths(unsafe)
        try checkWriteFailures(failures)
    }
}
