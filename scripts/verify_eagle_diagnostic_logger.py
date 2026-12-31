#!/usr/bin/env python3
"""Check owned diagnostics against the public logger in temporary directories.

Only fixture subprocess stdout/stderr and temporary log files are captured.
No app is installed; the app global logger and Prepare are never initialized.
The service keeps the existing app's Swift 5 concurrency mode. The separate
Core/adapter module gate retains its stronger strict-concurrency requirements.
"""
from pathlib import Path
from hashlib import sha256
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_eagle_core_project_membership import inspect_membership, load_project

INTEGRATION_REFERENCE = "fcdc40b"
LOG_FILES_REFERENCE = "a76dde3"
LOG_FILES_PATH = app_source_path("EagleAdapters/Diagnostics/EagleLogFiles.swift")
LOGS_VIEW = app_source_path("views/app/LogsView.swift")
KEYS_PATH = app_source_path("EagleCore/Preferences/EaglePreferenceKeys.swift")
MIGRATION_PATH = app_source_path("EagleAdapters/Preferences/EaglePreferenceMigration.swift")

SEARCH_PATH = app_source_path("EagleCore/Diagnostics/EagleLogSearch.swift")

PUBLIC_COMMIT = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_LOGGER_PATH = "lara/classes/Logger.swift"
PRE_SINGLE_OWNER_REFERENCE = "444f04bbe1939acc37c66e22478c78e457bc2e91"
LOGGER_BRIDGE_PATH = app_source_path("classes/Logger.swift")
OWNED_PATH = app_source_path("EagleServices/Diagnostics/EagleDiagnosticLogger.swift")
EXPECTED_BRIDGE = '''import Foundation
import Darwin

// Compatibility names for existing log consumers; implementation is Eagle-owned.
typealias Logger = EagleDiagnosticLogger

/// Prepare's kernelcache worker cannot access the MainActor global. The
/// installed logger has one nonisolated, lock-protected write entry point;
/// every route still uses the same file descriptor and visible log state.
nonisolated final class EaglePrepareDiagnosticBridge: @unchecked Sendable {
    static let shared = EaglePrepareDiagnosticBridge()
    private let lock = NSLock()
    private var logger: EagleDiagnosticLogger?

    func install(_ logger: EagleDiagnosticLogger) {
        lock.lock()
        self.logger = logger
        lock.unlock()
    }

    func log(_ message: String) {
        lock.lock()
        let current = logger
        lock.unlock()
        guard let current else {
            // A future caller may run before EagleApp.init installs the
            // logger. Expose that bootstrap fault without opening a second
            // file sink or crossing MainActor from this worker.
            let bytes = Data(("(eagle.prepare.log.bootstrap) " + message + "\\n").utf8.prefix(8192))
            bytes.withUnsafeBytes { buffer in
                if let base = buffer.baseAddress {
                    _ = Darwin.write(STDERR_FILENO, base, buffer.count)
                }
            }
            return
        }
        current.log(message)
    }
}

let globallogger: Logger = {
    let logger = Logger()
    EaglePrepareDiagnosticBridge.shared.install(logger)
    return logger
}()

extension EagleDiagnosticLogger {
    convenience init() {
        self.init(disableLogDividersKey: EaglePreferenceKeys.disableLogDividers)
    }
}
'''


def public_source(repo, path):
    return subprocess.run(
        ["git", "show", f"{PUBLIC_COMMIT}:{path}"], cwd=repo,
        check=True, capture_output=True, text=True, timeout=55,
    ).stdout


def projected_source(public, name):
    for old, new in (
        ("//  Logger.swift", f"//  {name}.swift"),
        ("let globallogger = Logger()\n\n", ""),
        ("class Logger: ObservableObject {", f"class {name}: ObservableObject {{"),
        ("    private let nobullshitkey = EaglePreferenceKeys.disableLogDividers",
         "    private let nobullshitkey: String\n    private let logDirectory: URL?"),
        ("    init() {\n        setuplogfile()\n    }",
         "    init(disableLogDividersKey: String, logDirectory: URL? = nil) {\n"
         "        self.nobullshitkey = disableLogDividersKey\n"
         "        self.logDirectory = logDirectory\n        setuplogfile()\n    }"),
        ("        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]",
         "        let docs = logDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]"),
    ):
        assert public.count(old) == 1, f"Public logger projection changed: {old}"
        public = public.replace(old, new)
    return public


def once(source, old, new):
    assert source.count(old) == 1, "File-log projection boundary changed: " + old[:90]
    return source.replace(old, new, 1)


def previous_source(repo, path):
    return subprocess.check_output(
        ["git", "show", f"{LOG_FILES_REFERENCE}:{path}"], cwd=repo, text=True
    )


def project_file_logging(previous):
    """Allow only Eagle paths and shared-inode append/truncate operations."""
    expected = previous
    old_clear = declaration(previous, "    func clear()")
    new_clear = once(old_clear, '''        if let url = logfileurl {
            try? logfilehandle?.close()
            try? "".write(to: url, atomically: true, encoding: .utf8)
            logfilehandle = try? FileHandle(forWritingTo: url)
        }''', '''        reopenlogfileondemand()
        // Native writers keep append descriptors open for this session.
        // Truncate the shared inode instead of replacing its pathname.
        try? logfilehandle?.truncate(atOffset: 0)
        _ = try? logfilehandle?.seekToEnd()''')
    expected = once(expected, old_clear, new_clear)

    old_setup = declaration(previous, "    private func setuplogfile()")
    new_setup = once(old_setup, '''        let url = docs.appendingPathComponent("lara.log")
        let previousURL = docs.appendingPathComponent("lara.previous.log")
        let olderURL = docs.appendingPathComponent("lara.previous.2.log")''', '''        let files = EagleLogFiles(directory: docs)
        let url = files.current
        let previousURL = files.previous
        let olderURL = files.older''')
    new_setup = once(new_setup, '''        if rotated, FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }

''', "")
    new_setup = once(new_setup,
        "        logfilehandle = try? FileHandle(forWritingTo: url)",
        "        logfilehandle = openLogForAppending(url)\n"
        "        if rotated { try? logfilehandle?.truncate(atOffset: 0) }")
    new_setup = once(new_setup, 'let separator = "lara started:', 'let separator = "Eagle started:')
    expected = once(expected, old_setup, new_setup)

    old_reopen = declaration(previous, "    private func reopenlogfileondemand()")
    new_reopen = once(old_reopen,
        "        logfilehandle = try? FileHandle(forWritingTo: url)",
        "        logfilehandle = openLogForAppending(url)")
    helper = '''    private func openLogForAppending(_ url: URL) -> FileHandle? {
        let descriptor = url.path.withCString { Darwin.open($0, O_WRONLY | O_APPEND) }
        guard descriptor >= 0 else { return nil }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

'''
    return once(expected, old_reopen, helper + new_reopen)


def project_safe_log_file_access(expected, owned):
    """Allow only descriptor-checked log/archive paths beyond the frozen logger."""
    creation = '''        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [
                FileAttributeKey.protectionKey: FileProtectionType.none
            ])
        }
'''
    for marker in ("    private func setuplogfile()", "    private func reopenlogfileondemand()"):
        old = declaration(expected, marker)
        assert old.count(creation) == 1, "Historical log creation boundary changed"
        updated = old.replace(creation, "", 1)
        if marker == "    private func setuplogfile()":
            updated = once(updated, "        \n        logfilehandle", "        logfilehandle")
        expected = once(expected, old, updated)

    for marker, required in (
        ("    private func preservePreviousLog(", ("archiveDestinationIsSafe(previousURL)",
                                                   "archiveDestinationIsSafe(olderURL)")),
        ("    private func tailData(", ("O_NOFOLLOW", "O_NONBLOCK", "fstat(descriptor",
                                              "status.st_nlink == 1", "while data.count < maximumBytes",
                                              "maximumBytes - data.count")),
        ("    private func openLogForAppending(", ("O_NOFOLLOW", "O_NONBLOCK", "O_CLOEXEC",
                                                       "O_CREAT | O_EXCL", "fstat(descriptor",
                                                       "status.st_nlink == 1")),
    ):
        old = declaration(expected, marker)
        new = declaration(owned, marker)
        assert all(piece in new for piece in required), "Unsafe log path: " + marker
        expected = once(expected, old, new)
    archive = declaration(owned, "    private func archiveDestinationIsSafe(")
    assert all(piece in archive for piece in ("Darwin.lstat", "S_IFREG", "status.st_nlink == 1"))
    insert_at = "    private func tailData("
    assert expected.count(insert_at) == 1
    return expected.replace(insert_at, archive + "\n\n" + insert_at, 1)


def project_utf8_log_stream(expected, owned):
    decoder = declaration(owned, "nonisolated struct EagleLogStreamDecoder")
    assert all(piece in decoder for piece in (
        "maximumPendingBytes = 16 * 1024", "Data(last.suffix(Self.maximumPendingBytes))",
        "String(decoding: $0, as: UTF8.self)",
    )), "Pipe decoder lost bounded, incremental UTF-8 framing"
    marker = "class EagleDiagnosticLogger: ObservableObject {"
    assert expected.count(marker) == 1
    decoder_comment = ("/// Frame pipe bytes before UTF-8 decoding so a multibyte scalar split across\n"
                       "/// reads does not discard an entire diagnostic chunk.\n")
    assert owned.count(decoder_comment + decoder) == 1
    expected = expected.replace(marker, decoder_comment + decoder + "\n\n" + marker, 1)
    expected = once(expected, '    private var panding = ""\n',
                    '    private var rawDecoder = EagleLogStreamDecoder()\n'
                    '    private let rawDecodeLock = NSLock()\n')
    expected = once(expected,
                    "            guard let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty else { return }\n"
                    "            self?.appendraw(chunk)",
                    "            self?.appendraw(data)")
    old = declaration(expected, "    private func appendraw(_ chunk: String)")
    new = declaration(owned, "    private func appendraw(_ chunk: Data)")
    assert all(piece in new for piece in (
        "rawDecodeLock.lock()", "rawDecoder.consume(chunk)", "rawDecodeLock.unlock()",
        "self.logs.append(contentsOf: filtered.suffix(400))", "appendtofile(filtered)",
    )), "Raw log delivery changed outside byte framing"
    return once(expected, old, new)


def project_output_lifecycle_lock(expected):
    """Serialize the saved stdout descriptor with log writes and capture stop."""
    expected = once(expected, "    private let rawDecodeLock = NSLock()\n",
                    "    private let rawDecodeLock = NSLock()\n"
                    "    // capture/stop may be requested on different queues by old callers.\n"
                    "    // Hold this across pipe teardown, always before fileLock.\n"
                    "    private let captureLock = NSLock()\n"
                    "    // Only one console write may retain a duplicated destination at a time.\n"
                    "    // Capture/stop never acquire this lock, so console backpressure cannot\n"
                    "    // block their descriptor transition.\n"
                    "    private let outputWriteLock = NSLock()\n")
    expected = once(expected, "    func capture() {\n        if stdoutpipe != nil { return }",
                    "    func capture() {\n        captureLock.lock()\n"
                    "        defer { captureLock.unlock() }\n        fileLock.lock()\n"
                    "        defer { fileLock.unlock() }\n        if stdoutpipe != nil { return }")
    stop = declaration(expected, "    func stopcapture()")
    stop = once(stop, "    func stopcapture() {\n        guard let pipe = stdoutpipe else { return }",
                "    func stopcapture() {\n        captureLock.lock()\n"
                "        defer { captureLock.unlock() }\n        guard let pipe = stdoutpipe else { return }")
    stop = once(stop, "        pipe.fileHandleForReading.readabilityHandler = nil",
                "        pipe.fileHandleForReading.readabilityHandler = nil\n"
                "        fileLock.lock()")
    stop = once(stop, "        try? pipe.fileHandleForWriting.close()\n"
                "        try? pipe.fileHandleForReading.close()\n        stdoutpipe = nil",
                "        stdoutpipe = nil")
    stop = once(stop, "        fileLock.lock()\n        defer { fileLock.unlock() }\n"
                "        if let handle = logfilehandle {",
                "        if let handle = logfilehandle {")
    stop = once(stop, "            logfilehandle = nil\n        }",
                "            logfilehandle = nil\n        }\n        fileLock.unlock()\n\n"
                "        // A queued readability callback may still be writing to the log.\n"
                "        // Close pipe handles after releasing the file/output lock so it cannot\n"
                "        // wait for a callback that is waiting for this lock.\n"
                "        try? pipe.fileHandleForWriting.close()\n"
                "        try? pipe.fileHandleForReading.close()")
    expected = once(expected, declaration(expected, "    func stopcapture()"), stop)
    expected = once(expected, "    private func emit(_ message: String) {\n"
                    "        if shouldignore(message) { return }\n"
                    "        guard ogstdout != -1 else { return }\n"
                    "        let line = message + \"\\n\"\n"
                    "        line.withCString { ptr in\n"
                    "            _ = Darwin.write(ogstdout, ptr, strlen(ptr))",
                    "    private func emit(_ message: String) {\n"
                    "        if shouldignore(message) { return }\n"
                    "        outputWriteLock.lock()\n"
                    "        defer { outputWriteLock.unlock() }\n"
                    "        fileLock.lock()\n"
                    "        // A console or parent pipe may block. Retain this exact destination\n"
                    "        // while the capture lifecycle changes, then write without its lock.\n"
                    "        let output = ogstdout == -1 ? -1 : Darwin.fcntl(ogstdout, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)\n"
                    "        fileLock.unlock()\n"
                    "        guard output >= 0 else { return }\n"
                    "        defer { _ = Darwin.close(output) }\n"
                    "        let line = message + \"\\n\"\n"
                    "        line.withCString { ptr in\n"
                    "            _ = Darwin.write(output, ptr, strlen(ptr))")
    return expected


def project_pinned_log_reopen(expected, owned):
    """Freeze the reviewed same-inode reopen change and no other logger edits."""
    expected = once(expected, "    private var logfilehandle: FileHandle?\n",
                    "    private var logfilehandle: FileHandle?\n"
                    "    // stopcapture closes the append descriptor. Reopening must return to this\n"
                    "    // session's file, never adopt a different regular file at the same name.\n"
                    "    private var pinnedLogDevice: dev_t?\n"
                    "    private var pinnedLogInode: ino_t?\n")
    reviewed_methods = {
        "    private func setuplogfile()":
            "cccf3051c814f3bd2cd5fd18eee9a2a066d4d3fd964fb6e5b8b173816e0b1d19",
        "    private func openLogForAppending(":
            "148a85d4c7025be6ef2e730d0233e0f5a647a5f552fb11f0f69c037145df22c4",
        "    private func reopenlogfileondemand()":
            "d6ad3e3e7171c5429a493a2d5a0cfc90a1d078d26bf926a4f253e3a5ebdde30b",
    }
    for marker, reviewed_digest in reviewed_methods.items():
        current = declaration(owned, marker)
        assert sha256(current.encode()).hexdigest() == reviewed_digest, \
            "Reviewed log identity path changed: " + marker
        expected = once(expected, declaration(expected, marker), current)
    return expected


def project_clear_result(expected, owned):
    """Permit only the reviewed file-first clear and observable failure result."""
    clear = declaration(owned, "    func clear() {")
    result = declaration(owned, "    func clearWithResult() -> Bool {")
    assert sha256(clear.encode()).hexdigest() == (
        "03d061e9f6f85816c22b0f3096b7d1a03767c432a2d9b623c9d4b97927db079e"
    )
    assert sha256(result.encode()).hexdigest() == (
        "96de93250d384477587112216451f113b19ac4aa308d23337e88a776fd25d6f8"
    )
    assert "    @discardableResult\n" + result in owned
    return once(
        expected, declaration(expected, "    func clear()"),
        clear + "\n\n    @discardableResult\n" + result,
    )


def project_prepare_actor_boundary(expected):
    """Permit only the reviewed synchronous worker write surface."""
    for before, after in (
        ("    private let outputWriteLock = NSLock()",
         "    nonisolated private let outputWriteLock = NSLock()"),
        ("    private var ogstdout: Int32 = -1",
         "    nonisolated(unsafe) private var ogstdout: Int32 = -1"),
        ("    private var logfilehandle: FileHandle?",
         "    nonisolated(unsafe) private var logfilehandle: FileHandle?"),
        ("    private let fileLock = NSRecursiveLock()",
         "    nonisolated private let fileLock = NSRecursiveLock()"),
        ("    private var lastFileSync: TimeInterval = 0",
         "    nonisolated(unsafe) private var lastFileSync: TimeInterval = 0"),
        ("    private let ignoredlogsubstrings = [",
         "    nonisolated private let ignoredlogsubstrings = ["),
        ("    func log(_ message: String) {",
         "    /// The immediate file and console writes use their existing locks. Only\n"
         "    /// visible state is delivered to MainActor by the queued closure.\n"
         "    nonisolated func log(_ message: String) {"),
        ("    private func emit(_ message: String) {",
         "    nonisolated private func emit(_ message: String) {"),
        ("    private func shouldignore(_ message: String) -> Bool {",
         "    nonisolated private func shouldignore(_ message: String) -> Bool {"),
        ("    private func isgarbageline(_ line: String) -> Bool {",
         "    nonisolated private func isgarbageline(_ line: String) -> Bool {"),
        ("    private func appendtofile(_ lines: [String]) {",
         "    nonisolated private func appendtofile(_ lines: [String]) {"),
    ):
        expected = once(expected, before, after)
    expected = once(
        expected,
        "    nonisolated func log(_ message: String) {\n        DispatchQueue.main.async {",
        "    nonisolated func log(_ message: String) {\n"
        "        // Queue presentation and append under one lock so clear cannot land\n"
        "        // between them. Console output happens after unlocking: it may block.\n"
        "        fileLock.lock()\n        DispatchQueue.main.async {",
    )
    expected = once(
        expected,
        "        appendtofile([message])\n        emit(message)",
        "        appendtofile([message])\n        fileLock.unlock()\n        emit(message)",
    )
    raw = declaration(expected, "    private func appendraw(_ chunk: Data)")
    assert "fileLock.lock()\n            DispatchQueue.main.async" in raw
    assert "appendtofile(filtered)\n            fileLock.unlock()" in raw
    return expected


def project_diagnostic_paths(previous):
    expected = once(previous, '''        let source = documents.appendingPathComponent("lara.log")
        let previousSource = documents.appendingPathComponent("lara.previous.log")
        let olderSource = documents.appendingPathComponent("lara.previous.2.log")''', '''        let files = EagleLogFiles(directory: documents)
        let source = files.current
        let previousSessions = files.previousSessions()''')
    return once(expected, '''        let previousLogText = readTail(previousSource, maximumBytes: 256 * 1024)
        let olderLogText = readTail(olderSource, maximumBytes: 256 * 1024)''', '''        let previousLogText = previousSessions.first.map { readTail($0, maximumBytes: 256 * 1024) }
            ?? "<not available>"
        let olderLogText = previousSessions.dropFirst().first.map { readTail($0, maximumBytes: 256 * 1024) }
            ?? "<not available>"''')


def project_prepare_report_refresh(previous):
    expected = once(previous, r'''        let filename = "Eagle-Prepare-Diagnostic-\(filenameTimestamp()).txt"
        let destination = destinationFolder.appendingPathComponent(filename)''', r'''        let filenameStem = "Eagle-Prepare-Diagnostic-\(filenameTimestamp())"
        var destination = destinationFolder.appendingPathComponent("\(filenameStem).txt")
        var sequence = 2
        while manager.fileExists(atPath: destination.path) {
            destination = destinationFolder.appendingPathComponent("\(filenameStem)-\(sequence).txt")
            sequence += 1
        }''')

    expected = once(expected, '''                .tint(.orange)
            } else {
                Button {
                    diagnostics.createReport()
                } label: {
                    HStack {
                        if diagnostics.isCreatingReport {
                            EagleRainbowSpinner(size: 18)
                        }
                        Text(EagleLocalization.text(en: "Create Prepare Report", es: "Crear reporte de preparación"))
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)
                .disabled(diagnostics.isCreatingReport)
            }''', '''                .tint(.orange)
                .disabled(diagnostics.isCreatingReport)

                createReportButton(EagleLocalization.text(
                    en: "Create New Prepare Report",
                    es: "Crear nuevo reporte de preparación"
                ))
                .buttonStyle(.bordered)
            } else {
                createReportButton(EagleLocalization.text(
                    en: "Create Prepare Report",
                    es: "Crear reporte de preparación"
                ))
                .buttonStyle(.borderedProminent)
            }''')

    card_tail = '''                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 1)
        }
    }
}
'''
    return once(expected, card_tail, card_tail[:-2] + '''
    private func createReportButton(_ title: String) -> some View {
        Button {
            diagnostics.createReport()
        } label: {
            HStack {
                if diagnostics.isCreatingReport {
                    EagleRainbowSpinner(size: 18)
                }
                Text(title)
                    .frame(maxWidth: .infinity)
            }
        }
        .controlSize(.large)
        .tint(.orange)
        .disabled(diagnostics.isCreatingReport)
    }
}
''')


def project_safe_report_paths(previous):
    old_method = declaration(previous, "    nonisolated private static func readTail(")
    replacement = '''        // Open the final path without following links. Documents can contain
        // files supplied through file sharing, but a diagnostic report must
        // only include an actual log file at the selected path.
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            return "<not available>"
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            return "<not available>"
        }'''
    old_open = '''        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return "<not available>"
        }
        defer { try? handle.close() }'''
    new_method = once(old_method, old_open, replacement)
    return once(previous, old_method, new_method)


def project_prepare_admission_label(previous):
    """Keep the report's Prepare label aligned with the admission gate."""
    expected = once(
        previous,
        r'Prepare support: \(support.status.rawValue) [\(support.reason.rawValue)]',
        r'Prepare support: \(EaglePrepareSupportDescription.text(support, simulator: isSimulator))',
    )
    simulator_helper = '''    private static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

'''
    return once(expected, "    nonisolated private static func sysctlString(",
                simulator_helper + "    nonisolated private static func sysctlString(")


def verify_sources(repo):
    public = public_source(repo, PUBLIC_LOGGER_PATH)
    # Preserve the historical public parity fixture. The current product uses
    # a different C owner and is exercised by verify_eagle_diagnostic_single_owner.py.
    owned = subprocess.check_output(
        ["git", "show", f"{PRE_SINGLE_OWNER_REFERENCE}:{OWNED_PATH}"],
        cwd=repo, text=True,
    )
    previous = previous_source(repo, OWNED_PATH)
    assert previous == projected_source(public, "EagleDiagnosticLogger"), \
        "Frozen logger reference changed beyond the original ownership projection"
    expected_logger = project_pinned_log_reopen(project_output_lifecycle_lock(
        project_utf8_log_stream(
            project_safe_log_file_access(project_file_logging(previous), owned), owned
        )
    ), owned)
    expected_logger = project_clear_result(expected_logger, owned)
    assert owned == project_prepare_actor_boundary(expected_logger), (
        "Logging changed outside reviewed I/O and worker actor boundaries"
    )
    assert (repo / LOGGER_BRIDGE_PATH).read_text() == EXPECTED_BRIDGE, \
        "Legacy logger alias, single global instance or default preference binding changed"
    assert all(name not in owned for name in (
        "laramgr", "EagleAccessManager", "RemoteCall", "DarkSword", "EaglePreferenceKeys", "globallogger",
    )), "Owned logger depends on app or native-access implementations"
    # Manager/history routing has its own fixture. The logger service must not
    # depend on Dock screen layout or its unrelated historical projection.
    path = app_source_path("classes/EaglePrepareDiagnostics.swift")
    diagnostics = public_source(repo, "lara/classes/EaglePrepareDiagnostics.swift")
    assert diagnostics.count("LaraL10n.text(") == 4
    diagnostics = diagnostics.replace("LaraL10n.text(", "EagleLocalization.text(")
    assert previous_source(repo, path) == diagnostics, "Frozen diagnostics reference changed"
    expected_diagnostics = project_safe_report_paths(
        project_prepare_report_refresh(project_diagnostic_paths(diagnostics))
    )
    expected_diagnostics = project_prepare_admission_label(expected_diagnostics)
    current_diagnostics = (repo / path).read_text()
    runtime_snapshot = (
        "        \\(EagleSupportSnapshot.runtimeText(manager: .shared, version: os, simulator: isSimulator, modelIdentifier: devicemachine()))\n"
    )
    assert current_diagnostics.count(runtime_snapshot) == 1, "Prepare runtime snapshot missing or duplicated"
    hotd0g_state = "        \\(EagleHotd0gAccessState.shared.diagnosticText())\n"
    assert current_diagnostics.count(hotd0g_state) == 1, "Hotd0g access state missing or duplicated"
    binary_identity = (
        "        Eagle module UUID (binary only): \\(EagleExecutableIdentity.currentUUID)\n"
        "        Host executable UUID (binary only): \\(EagleExecutableIdentity.hostUUID)\n"
    )
    assert current_diagnostics.count(binary_identity) == 1, "Prepare binary identity missing or duplicated"
    expected_diagnostics = once(
        expected_diagnostics,
        "        Device: \\(machine)\n",
        binary_identity + "        Device: \\(machine)\n",
    )
    expected_diagnostics = once(
        expected_diagnostics,
        "        Launch context: \\(launchContext)\n",
        runtime_snapshot + hotd0g_state + "        Launch context: \\(launchContext)\n",
    )
    writer = declaration(current_diagnostics, "    nonisolated private static func writeReport(")
    pruning = declaration(current_diagnostics, "    nonisolated private static func pruneReports(")
    for snippet in ("Darwin.openat(documentsFD", "O_NOFOLLOW", "Darwin.renameatx_np(",
                    "UInt32(RENAME_EXCL)", ".completeFileProtectionUntilFirstUserAuthentication",
                    "pruneReports(in: reportsFD", "fstatat(documentsFD"):
        assert snippet in writer, "Prepare report lost descriptor-anchored publication: " + snippet
    for snippet in ("fdopendir(scanFD)", "fstatat(folderFD", "AT_SYMLINK_NOFOLLOW",
                    "unlinkat(folderFD", "protectedName"):
        assert snippet in pruning, "Prepare report lost descriptor-anchored pruning: " + snippet
    for marker, current_method in (
        ("    nonisolated private static func writeReport(", writer),
        ("    nonisolated private static func pruneReports(", pruning),
    ):
        baseline_method = declaration(expected_diagnostics, marker)
        expected_diagnostics = once(expected_diagnostics, baseline_method, current_method)
    expected_diagnostics = once(
        expected_diagnostics,
        'If Prepare fails or the iPhone restarts, create and share this report.',
        'If Prepare or Apply fails, or the device restarts, create and share this report.',
    )
    expected_diagnostics = once(
        expected_diagnostics,
        'Si Preparar falla o el iPhone se reinicia, crea y comparte este reporte.',
        'Si Preparar o Aplicar falla, o el dispositivo se reinicia, crea y comparte este reporte.',
    )
    for old, new in (
        ('Passive, user-triggered diagnostics for Prepare.',
         'Passive, user-triggered diagnostics for Prepare and Apply.'),
        ('en: "Prepare diagnostics"', 'en: "Prepare and Apply diagnostics"'),
        ('es: "Diagnóstico de preparación"', 'es: "Diagnóstico de Preparar y Aplicar"'),
        ('en: "Share Prepare Report"', 'en: "Share Diagnostic Report"'),
        ('es: "Compartir reporte de preparación"', 'es: "Compartir reporte de diagnóstico"'),
        ('en: "Create New Prepare Report"', 'en: "Create New Diagnostic Report"'),
        ('es: "Crear nuevo reporte de preparación"', 'es: "Crear nuevo reporte de diagnóstico"'),
        ('en: "Create Prepare Report"', 'en: "Create Diagnostic Report"'),
        ('es: "Crear reporte de preparación"', 'es: "Crear reporte de diagnóstico"'),
    ):
        expected_diagnostics = once(expected_diagnostics, old, new)
    assert current_diagnostics == expected_diagnostics, f"Unrelated consumer changed: {path}"

    previous_preferences = public_source(repo, "lara/config/EaglePreferenceMigration.swift")
    migration_start = previous_preferences.index("enum EaglePreferenceMigration")
    assert (repo / KEYS_PATH).read_text() == previous_preferences[:migration_start].rstrip().replace(
        "enum EaglePreferenceKeys", "nonisolated enum EaglePreferenceKeys", 1
    ) + "\n"
    assert (repo / MIGRATION_PATH).read_text() == "import Foundation\n\n" + previous_preferences[migration_start:]

    expected_view = public_source(repo, "lara/views/app/LogsView.swift")
    old_filter = declaration(expected_view, "    private var filteredLogs:")
    expected_view = expected_view.replace(old_filter + "\n\n", "", 1)
    expected_view = expected_view.replace(
        "    var body: some View {\n",
        "    var body: some View {\n"
        "        let filteredLogs = EagleLogSearch.matches(in: logger.logs, query: searchText)\n\n",
        1,
    )
    expected_view = expected_view.replace("var logger: Logger", "var logger: EagleDiagnosticLogger")
    assert expected_view.count("//  lara\n") == 1
    expected_view = expected_view.replace("//  lara\n", "", 1)
    expected_view = expected_view.replace("LaraL10n", "EagleLocalization")
    assert previous_source(repo, LOGS_VIEW) == expected_view, "Frozen log-view reference changed"
    expected_view = once(expected_view, 'return docs.appendingPathComponent("lara.log")',
        "return EagleLogFiles(directory: docs).current")
    historical_view = subprocess.check_output(
        ["git", "show", f"{PRE_SINGLE_OWNER_REFERENCE}:{LOGS_VIEW}"],
        cwd=repo, text=True,
    )
    assert historical_view == expected_view
    content = (repo / app_source_path("views/app/ContentView.swift")).read_text()
    assert "if !logger.clearWithResult()" in content, "Inline log clear hides persistence failure"

    app_path = app_source_path("EagleApp.swift")
    root = (repo / app_path).read_text()
    reference = subprocess.check_output(["git", "show", f"{INTEGRATION_REFERENCE}:lara/EagleApp.swift"], cwd=repo, text=True)
    for marker in ("    init()", "    private func handleScenePhase("):
        if marker == "    init()":
            from eagle_identity_startup_test_support import runtime_startup
            _, current_lifecycle = runtime_startup(root)
        else:
            current_lifecycle = declaration(root, marker)
        if marker == "    init()":
            kamui_recovery = '''        // Repair only Eagle's interrupted App Group cache lease before any
        // gallery action. An unknown symlink or conflicting directory is left
        // intact and the later access probe will fail closed.
        do {
            _ = try EagleKamuiBridge.recoverInterruptedLease()
        } catch {
            NSLog("(kamui lease recovery) %@", error.localizedDescription)
        }
'''
            assert current_lifecycle.count(kamui_recovery) == 1, "Kamui lease recovery boundary changed"
            current_lifecycle = current_lifecycle.replace(kamui_recovery, "", 1)
            language_bootstrap = '''        EagleLanguage.migratePreference(defaults: .standard)
        _language = AppStorage(
            wrappedValue: EagleLanguage.resolve(defaults: .standard), EagleLanguage.storageKey
        )
'''
            assert current_lifecycle.count(language_bootstrap) == 1, "Language startup boundary changed"
            current_lifecycle = current_lifecycle.replace(language_bootstrap, "", 1)
            current_lifecycle = once(current_lifecycle, "        EagleMigrateEnginePreferences(.standard)\n", "")
            current_lifecycle = once(current_lifecycle, "        EagleStyleRecoveryStorage.shared.prewarmLegacyImportIfPresent()\n", "")
            guarded_picker = '''        if let fixMethod = class_getInstanceMethod(
            UIDocumentPickerViewController.self,
            #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:))
        ), let origMethod = class_getInstanceMethod(
            UIDocumentPickerViewController.self,
            #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:))
        ) {
            method_exchangeImplementations(origMethod, fixMethod)
        } else {
            NSLog("(document picker) initializer fix unavailable; continuing without swizzle")
        }
'''
            historical_picker = '''        let fixMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:)))!
        let origMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:)))!
        method_exchangeImplementations(origMethod, fixMethod)
'''
            current_lifecycle = once(current_lifecycle, guarded_picker, historical_picker)
        expected_lifecycle = declaration(reference, marker)
        if "handleScenePhase" in marker:
            # The owner removed Scenes, and with them the shortcut that waited for the app to come back.
            expected_lifecycle = once(expected_lifecycle, """            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if !showingStableUpdate {
                    EagleSceneManager.shared.applyPendingShortcutIfNeeded()
                }
            }
""", "")
        assert current_lifecycle == expected_lifecycle, "Logger lifecycle changed"
    assert root.count("globallogger.capture()") == 2 and root.count("globallogger.flushToDisk()") == 1
    membership = inspect_membership(load_project(repo), repo)
    assert all(path in membership["source_paths"] for path in (OWNED_PATH, SEARCH_PATH, LOG_FILES_PATH))
    from verify_eagle_diagnostic_single_owner import native_unit
    native_unit()
    return public


def run(command, **kwargs):
    return subprocess.run(command, check=True, timeout=55, **kwargs)


def main():
    repo = Path(__file__).resolve().parents[1]
    public = verify_sources(repo)
    print("PASS: frozen pre-single-owner public logger parity and current native single-owner source gate", flush=True)
    with tempfile.TemporaryDirectory(prefix="eagle-diagnostic-logger-") as directory:
        work = Path(directory)
        reference = work / "PublicDiagnosticLogger.swift"
        reference.write_text(projected_source(public, "PublicDiagnosticLogger"))
        historical_logger = work / "EagleDiagnosticLogger.swift"
        historical_logger.write_text(subprocess.check_output(
            ["git", "show", f"{PRE_SINGLE_OWNER_REFERENCE}:{OWNED_PATH}"],
            cwd=repo, text=True,
        ))
        # Match the app's concurrency mode without changing its capture behavior.
        # Complete strict-concurrency checking of the inherited FileHandle
        # callback is a separate, still-unresolved baseline limitation.
        flags = ["-swift-version", "5", "-default-isolation", "MainActor", "-parse-as-library"]
        executable = work / "logger-checks"
        run([
            "xcrun", "--sdk", "macosx", "swiftc", *flags, str(repo / LOG_FILES_PATH), str(historical_logger),
            str(repo / LOGGER_BRIDGE_PATH), str(repo / KEYS_PATH), str(repo / MIGRATION_PATH),
            str(reference), str(repo / SEARCH_PATH), str(repo / "scripts/verify_eagle_diagnostic_logger.swift"),
            "-o", str(executable),
        ])
        for mode in ("stream-decoder", "presentation", "rotation", "unsafe-paths", "failed-clear",
                     "owned-capture", "public-capture", "concurrent-output",
                     "competing-lifecycle", "blocked-original-output"):
            fixture = work / mode
            fixture.mkdir()
            run([str(executable), mode, str(fixture)])

        sdk = run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], capture_output=True, text=True).stdout.strip()
        for name, optimization in (("Debug", "-Onone"), ("Release", "-O")):
            module = "EagleDiagnostics" + name
            output = work / ("lib" + module + ".a")
            run([
                "xcrun", "--sdk", "iphoneos", "swiftc", *flags, optimization,
                "-target", "arm64-apple-ios16.0", "-sdk", sdk, "-emit-module",
                "-emit-library", "-static", "-module-name", module,
                "-emit-module-path", str(work / (module + ".swiftmodule")),
                str(repo / LOG_FILES_PATH), str(historical_logger), "-o", str(output),
            ])
            symbols = run(["xcrun", "nm", "-u", str(output)], capture_output=True, text=True).stdout
            assert all(name not in symbols for name in ("laramgr", "EagleAccessManager", "RemoteCall", "DarkSword", "EaglePreferenceKeys"))
            print(f"PASS: isolated {name} iOS diagnostic service, original Swift 5 concurrency mode", flush=True)
    print("PASS: temporary logs/fixtures removed; no device, IPA or app-global logger initialization", flush=True)


if __name__ == "__main__":
    main()
