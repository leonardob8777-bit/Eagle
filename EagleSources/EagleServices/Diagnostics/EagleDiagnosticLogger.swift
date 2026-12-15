//
//  EagleDiagnosticLogger.swift
//  mowiwewgewawt
//  bacon why would you do that
//  teehee :3
//  yeah yeah teehee all you want 
//
//  I love that you just straight skidded this from jessi lmfao
//  skidding is my specialty.
//
//  Created by roooot on 15.11.25.
//

import Foundation
import Darwin
import Combine
import SwiftUI

/// Frame pipe bytes before UTF-8 decoding so a multibyte scalar split across
/// reads does not discard an entire diagnostic chunk.
nonisolated struct EagleLogStreamDecoder {
    static let maximumPendingBytes = 16 * 1024
    private var pending = Data()

    var pendingByteCount: Int { pending.count }

    mutating func consume(_ chunk: Data) -> [String] {
        guard !chunk.isEmpty else { return [] }
        var combined = pending
        combined.append(chunk)
        let pieces = combined.split(separator: 0x0A, omittingEmptySubsequences: false)
        if let last = pieces.last {
            pending = Data(last.suffix(Self.maximumPendingBytes))
        }
        return pieces.dropLast().map { String(decoding: $0, as: UTF8.self) }
    }
}

class EagleDiagnosticLogger: ObservableObject {
    @Published private(set) var filePersistenceNotice: String?
    nonisolated private let sinkOwnerToken = UInt64.random(in: 1...UInt64.max)
    nonisolated private let ownsDiagnosticSink: Bool

    func refreshFilePersistenceNotice() {
        if !ownsDiagnosticSink {
            DispatchQueue.main.async {
                let notice = "Another logger owns the diagnostic file"
                if self.filePersistenceNotice != notice { self.filePersistenceNotice = notice }
            }
            return
        }
        let notice: String?
        switch eagle_diagnostic_sink_state() {
        case 0:
            notice = nil
        case 1: notice = "Log file unavailable; diagnostics pending in memory"
        case 3: notice = "Log filename changed; diagnostics remain in the original file"
        default: notice = "Log file failed; diagnostics may be incomplete"
        }
        DispatchQueue.main.async {
            if self.filePersistenceNotice != notice { self.filePersistenceNotice = notice }
        }
    }

    private func namedLogMatchesPinnedIdentity() -> Bool {
        guard let url = logfileurl,
              let device = pinnedLogDevice,
              let inode = pinnedLogInode else { return false }
        var named = stat()
        let result = url.path.withCString { Darwin.lstat($0, &named) }
        return result == 0 &&
            named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            named.st_nlink == 1 &&
            named.st_dev == device && named.st_ino == inode
    }

    @Published var logs: [String] = []

    private var lastmessage: String?
    private var repeatCount = 0
    private var lastwasdivider = false
    private var pendingdivider = false
    private var stdoutpipe: Pipe?
    private var rawDecoder = EagleLogStreamDecoder()
    private let rawDecodeLock = NSLock()
    // capture/stop may be requested on different queues by old callers.
    // Hold this across pipe teardown, always before fileLock.
    private let captureLock = NSLock()
    // Only one console write may retain a duplicated destination at a time.
    // Capture/stop never acquire this lock, so console backpressure cannot
    // block their descriptor transition.
    nonisolated private let outputWriteLock = NSLock()
    nonisolated(unsafe) private var ogstdout: Int32 = -1
    private var ogstderr: Int32 = -1
    private var logfileurl: URL?
    nonisolated(unsafe) private var logfilehandle: FileHandle?
    // Capture does not own the append descriptor. If initial installation
    // fails, a bounded retry may only reopen this session's pinned inode.
    private var pinnedLogDevice: dev_t?
    private var pinnedLogInode: ino_t?
    private var pendingSessionReset = false
    private var failedInstallAttempts = 0
    private let maximumInstallAttempts = 3
    nonisolated private let fileLock = NSRecursiveLock()
    nonisolated(unsafe) private var lastFileSync: TimeInterval = 0

#if EAGLE_PRODUCT_SINK
    // Isolated fixture hook: replace the pathname between read and open.
    static var testBeforeStartupLogOpen: (() -> Void)?
#endif

    private func trimVisibleLogs() {
        // Both raw native lines and grouped UI messages must be bounded.
        if let index = logs.indices.last, logs[index].utf8.count > 8192 {
            logs[index] = String(logs[index].suffix(4096))
        }
        if logs.count > 400 { logs.removeFirst(logs.count - 400) }
    }

    func flushToDisk() {
        fileLock.lock()
        defer { fileLock.unlock() }
        if ownsDiagnosticSink { _ = eagle_diagnostic_sink_sync() }
        lastFileSync = ProcessInfo.processInfo.systemUptime
    }
    private let nobullshitkey: String
    nonisolated private let logDirectory: URL?
    nonisolated private let ignoredlogsubstrings = [
        "Faulty glyph",
        "outline detected - replacing with a space/null glyph",
        "Gesture:",
        "tcp_output [",
        "com.apple.UIKit.dragInitiation",
        "OSLOG",
        "_UISystemGestureGateGestureRecognizer",
        "UITouch",
        "gestureRecognizers",
        "graph: {(",
        "UILongPressGestureRecognizer",
        "UIScrollViewPanGestureRecognizer",
        "UIScrollViewDelayedTouchesBeganGestureRecognizer",
        "_UISwipeActionPanGestureRecognizer",
        "_UISecondaryClickDriverGestureRecognizer",
        "SwiftUI.UIHostingViewDebugLayer",
        "ValueType:",
        "EventType:",
        "AttributeDataLength:",
        "AttributeData:",
        "SenderID:",
        "Timestamp:",
        "TransducerType:",
        "TransducerIndex:",
        "GenerationCount:",
        "WillUpdateMask:",
        "DidUpdateMask:",
        "Pressure:",
        "AuxiliaryPressure:",
        "TiltX:",
        "TiltY:",
        "MajorRadius:",
        "MinorRadius:",
        "Accuracy:",
        "Quality:",
        "Density:",
        "Irregularity:",
        "Range:",
        "Touch:",
        "Events:",
        "ChildEvents:",
        "DisplayIntegrated:",
        "BuiltIn:",
        "EventMask:",
        "ButtonMask:",
        "Flags:",
        "Identity:",
        "Twist:",
        "X:",
        "Y:",
        "Z:",
        "Total Latency:",
        "Timestamp type:",
        "lara[",
        "};",
        "NSLayoutConstraint",
        "   \"",
    ]

    init(disableLogDividersKey: String, logDirectory: URL? = nil) {
        self.nobullshitkey = disableLogDividersKey
        self.logDirectory = logDirectory
        ownsDiagnosticSink = eagle_diagnostic_sink_claim(sinkOwnerToken) == 0
        if ownsDiagnosticSink { setuplogfile() }
        else { refreshFilePersistenceNotice() }
    }

    /// Share a copy of the pinned inode, never the mutable Documents pathname.
    /// The caller removes the returned private directory after sharing.
    nonisolated func makeShareSnapshot() throws -> URL {
        let docs = logDirectory ?? FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask
        )[0]
        let source = EagleLogFiles(directory: docs).current
        let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EagleLogExport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: exportDirectory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        let destination = exportDirectory.appendingPathComponent("eagle.log")
        let descriptor = destination.path.withCString {
            Darwin.open($0, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                        S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else {
            try? FileManager.default.removeItem(at: exportDirectory)
            throw CocoaError(.fileWriteUnknown)
        }
        let copied = source.path.withCString {
            eagle_diagnostic_sink_snapshot_to_fd(
                sinkOwnerToken, $0, descriptor, 64 * 1024 * 1024
            ) == 0
        }
        let closed = Darwin.close(descriptor) == 0
        guard copied && closed else {
            try? FileManager.default.removeItem(at: exportDirectory)
            throw CocoaError(.fileReadUnknown)
        }
        return destination
    }

    /// The immediate file and console writes use their existing locks. Only
    /// visible state is delivered to MainActor by the queued closure.
    func presentNativeLog(_ message: String) {
        fileLock.lock()
        DispatchQueue.main.async {
            let dividersEnabled = !UserDefaults.standard.bool(forKey: self.nobullshitkey)
            if dividersEnabled && self.pendingdivider {
                self.divider()
                self.pendingdivider = false
            } else if !dividersEnabled {
                self.pendingdivider = false
                self.lastwasdivider = false
            }

            if message == self.lastmessage {
                self.repeatCount += 1
                if let lastIndex = self.logs.indices.last {
                    self.logs[lastIndex] = "\(message) (\(self.repeatCount + 1)x)"
                }
            } else {
                self.repeatCount = 0
                if dividersEnabled {
                    if self.lastwasdivider || self.logs.isEmpty {
                        self.logs.append(message)
                    } else {
                        self.logs[self.logs.count - 1] += "\n" + message
                    }
                } else {
                    self.logs.append(message)
                }
                self.lastmessage = message
            }

            self.lastwasdivider = false
            self.trimVisibleLogs()
        }
        fileLock.unlock()
        refreshFilePersistenceNotice()
        emit(message)
    }

    nonisolated func log(_ message: String) {
        // Queue presentation and append under one lock so clear cannot land
        // between them. Console output happens after unlocking: it may block.
        fileLock.lock()
        DispatchQueue.main.async {
            let dividersEnabled = !UserDefaults.standard.bool(forKey: self.nobullshitkey)
            if dividersEnabled && self.pendingdivider {
                self.divider()
                self.pendingdivider = false
            } else if !dividersEnabled {
                self.pendingdivider = false
                self.lastwasdivider = false
            }

            if message == self.lastmessage {
                self.repeatCount += 1
                if let lastIndex = self.logs.indices.last {
                    self.logs[lastIndex] = "\(message) (\(self.repeatCount + 1)x)"
                }
            } else {
                self.repeatCount = 0
                if dividersEnabled {
                    if self.lastwasdivider || self.logs.isEmpty {
                        self.logs.append(message)
                    } else {
                        self.logs[self.logs.count - 1] += "\n" + message
                    }
                } else {
                    self.logs.append(message)
                }
                self.lastmessage = message
            }

            self.lastwasdivider = false
            self.trimVisibleLogs()
        }

        appendtofile([message])
        fileLock.unlock()
        emit(message)
    }

    func divider() {
        if UserDefaults.standard.bool(forKey: nobullshitkey) { return }
        DispatchQueue.main.async {
            self.lastwasdivider = true
            self.lastmessage = nil
            self.repeatCount = 0
        }
    }
    
    func enclosedlog(_ message: String) {
        if UserDefaults.standard.bool(forKey: nobullshitkey) {
            log(message)
            return
        }
        DispatchQueue.main.async {
            if !self.lastwasdivider && !self.logs.isEmpty {
                self.divider()
            }
            
            if self.lastwasdivider || self.logs.isEmpty {
                self.logs.append(message)
            } else {
                self.logs[self.logs.count - 1] += "\n" + message
            }
            
            self.lastwasdivider = false
            self.pendingdivider = true
            self.trimVisibleLogs()
        }
    }
    
    func flushdivider() {
        if UserDefaults.standard.bool(forKey: nobullshitkey) { return }
        DispatchQueue.main.async {
            if self.pendingdivider {
                self.divider()
                self.pendingdivider = false
            }
        }
    }

    func clear() {
        _ = clearWithResult()
    }

    @discardableResult
    func clearWithResult() -> Bool {
        guard ownsDiagnosticSink else { refreshFilePersistenceNotice(); return false }
        fileLock.lock()
        defer { fileLock.unlock() }
        reopenlogfileondemand()
        guard namedLogMatchesPinnedIdentity() else {
            refreshFilePersistenceNotice()
            return false
        }
        let result = eagle_diagnostic_sink_clear()
        refreshFilePersistenceNotice()
        guard result == 0, namedLogMatchesPinnedIdentity() else { return false }
        DispatchQueue.main.async {
            self.logs.removeAll()
            self.lastwasdivider = false
            self.pendingdivider = false
            self.lastmessage = nil
            self.repeatCount = 0
        }
        return true
    }

    func capture() {
        guard ownsDiagnosticSink else { refreshFilePersistenceNotice(); return }
        captureLock.lock()
        defer { captureLock.unlock() }
        fileLock.lock()
        defer { fileLock.unlock() }
        if stdoutpipe != nil { return }
        reopenlogfileondemand()

        let pipe = Pipe()
        stdoutpipe = pipe

        ogstdout = dup(STDOUT_FILENO)
        ogstderr = dup(STDERR_FILENO)

        setvbuf(stdout, nil, _IOLBF, 0)
        setvbuf(stderr, nil, _IOLBF, 0)

        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { return }
            self?.appendraw(data)
        }
    }

    func stopcapture() {
        captureLock.lock()
        defer { captureLock.unlock() }
        guard let pipe = stdoutpipe else { return }
        pipe.fileHandleForReading.readabilityHandler = nil
        fileLock.lock()

        if ogstdout != -1 {
            dup2(ogstdout, STDOUT_FILENO)
            close(ogstdout)
            ogstdout = -1
        }
        if ogstderr != -1 {
            dup2(ogstderr, STDERR_FILENO)
            close(ogstderr)
            ogstderr = -1
        }

        stdoutpipe = nil

        // The file owner lives for this process, independent of
        // whether stdout/stderr capture is currently enabled.
        if ownsDiagnosticSink { _ = eagle_diagnostic_sink_sync() }
        fileLock.unlock()

        // A queued readability callback may still be writing to the log.
        // Close pipe handles after releasing the file/output lock so it cannot
        // wait for a callback that is waiting for this lock.
        try? pipe.fileHandleForWriting.close()
        try? pipe.fileHandleForReading.close()
    }

    private func appendraw(_ chunk: Data) {
        rawDecodeLock.lock()
        let lines = rawDecoder.consume(chunk)
        rawDecodeLock.unlock()
        if !lines.isEmpty {
            let filtered = lines.filter { !shouldignore($0) }.map { String($0.prefix(8192)) }
            fileLock.lock()
            DispatchQueue.main.async {
                self.logs.append(contentsOf: filtered.suffix(400))
                self.trimVisibleLogs()
            }
            appendtofile(filtered)
            fileLock.unlock()
            for line in filtered {
                emit(line)
            }
        }
    }

    nonisolated private func emit(_ message: String) {
        if shouldignore(message) { return }
        outputWriteLock.lock()
        defer { outputWriteLock.unlock() }
        fileLock.lock()
        // A console or parent pipe may block. Retain this exact destination
        // while the capture lifecycle changes, then write without its lock.
        let output = ogstdout == -1 ? -1 : Darwin.fcntl(ogstdout, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)
        fileLock.unlock()
        guard output >= 0 else { return }
        defer { _ = Darwin.close(output) }
        let line = message + "\n"
        line.withCString { ptr in
            _ = Darwin.write(output, ptr, strlen(ptr))
        }
    }

    nonisolated private func shouldignore(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return true
        }
        if isgarbageline(trimmed) {
            return true
        }
        for fragment in ignoredlogsubstrings {
            if message.contains(fragment) {
                return true
            }
        }
        return false
    }

    nonisolated private func isgarbageline(_ line: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "0123456789-+|*.:(){}[]/\\_ \t")
        if line.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return true
        }
        if line == ")}" || line == ")}," || line == ")}))" {
            return true
        }
        return false
    }

    private func setuplogfile() {
        let docs = logDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let files = EagleLogFiles(directory: docs)
        let url = files.current
        let previousURL = files.previous
        let olderURL = files.older
        logfileurl = url

        // Preserve the end of the previous session before opening a new log.
        // This runs once during Logger initialization, before stdout capture or
        // Prepare; it never writes while ds_run is executing. If archiving
        // fails after a safe read, append to that same inode without reset.
        // If the current file cannot be safely read, leave persistence pending.
        let startup = preservePreviousLog(
            currentURL: url,
            previousURL: previousURL,
            olderURL: olderURL,
            maximumBytes: 512 * 1024
        )
        let startupIdentity: (dev_t, ino_t)?
        let createOnly: Bool
        switch startup {
        case .existing(let device, let inode, let rotate):
            startupIdentity = (device, inode)
            pinnedLogDevice = device
            pinnedLogInode = inode
            pendingSessionReset = rotate
            createOnly = false
        case .absent:
            startupIdentity = nil
            createOnly = true
        case .unavailable:
            startupIdentity = nil
            createOnly = false
        }
#if EAGLE_PRODUCT_SINK
        Self.testBeforeStartupLogOpen?()
#endif
        if case .unavailable = startup {
            logfilehandle = nil
        } else {
            logfilehandle = openLogForAppending(
                url, expectedIdentity: startupIdentity, createOnly: createOnly
            )
        }
        if let handle = logfilehandle {
            var opened = stat()
            if Darwin.fstat(handle.fileDescriptor, &opened) == 0 {
                pinnedLogDevice = opened.st_dev
                pinnedLogInode = opened.st_ino
            } else {
                try? handle.close()
                logfilehandle = nil
            }
        }
        installOpenedLogIfNeeded()
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let separator = "Eagle started: \(formatter.string(from: Date()))"
        self.logs = [separator]
        self.lastwasdivider = true
        
        if let data = (separator + "\n").data(using: .utf8) {
            data.withUnsafeBytes { raw in
                if let pointer = raw.baseAddress {
                    _ = eagle_diagnostic_sink_append(pointer, raw.count, 1)
                }
            }
        }
        refreshFilePersistenceNotice()
    }

    private enum StartupLog {
        case existing(dev_t, ino_t, rotate: Bool)
        case absent
        case unavailable
    }

    private struct LogTail {
        let data: Data
        let device: dev_t
        let inode: ino_t
    }

    private func preservePreviousLog(
        currentURL: URL,
        previousURL: URL,
        olderURL: URL,
        maximumBytes: Int
    ) -> StartupLog {
        let manager = FileManager.default
        let current: LogTail
        do {
            current = try tailData(from: currentURL, maximumBytes: maximumBytes)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain &&
            error.code == Int(ENOENT) {
            return .absent
        } catch {
            return .unavailable
        }
        let identity = StartupLog.existing(current.device, current.inode, rotate: false)
        guard archiveDestinationIsSafe(previousURL),
              archiveDestinationIsSafe(olderURL) else { return identity }

        do {
            if manager.fileExists(atPath: previousURL.path) {
                let olderData = try tailData(
                    from: previousURL,
                    maximumBytes: maximumBytes
                )
                if !olderData.data.isEmpty {
                    try olderData.data.write(to: olderURL, options: .atomic)
                }
            }
            if !current.data.isEmpty {
                try current.data.write(to: previousURL, options: .atomic)
            }
            for preservedURL in [previousURL, olderURL]
            where manager.fileExists(atPath: preservedURL.path) {
                try? manager.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: preservedURL.path
                )
            }
            return .existing(current.device, current.inode, rotate: true)
        } catch {
            return identity
        }
    }

    private func archiveDestinationIsSafe(_ url: URL) -> Bool {
        var status = stat()
        let result = url.path.withCString { Darwin.lstat($0, &status) }
        if result != 0 { return errno == ENOENT }
        return status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            status.st_nlink == 1
    }

    private func tailData(from url: URL, maximumBytes: Int) throws -> LogTail {
        guard maximumBytes > 0 else { throw CocoaError(.fileReadUnknown) }
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard Darwin.fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              status.st_nlink == 1,
              status.st_size >= 0 else { throw CocoaError(.fileReadUnknown) }
        let byteCount = UInt64(status.st_size)
        guard byteCount > 0 else {
            return LogTail(data: Data(), device: status.st_dev, inode: status.st_ino)
        }
        let limit = UInt64(max(1, maximumBytes))
        if byteCount > limit {
            try handle.seek(toOffset: byteCount - limit)
        }
        var data = Data()
        data.reserveCapacity(Int(min(byteCount, limit)))
        while data.count < maximumBytes {
            let chunk = try handle.read(upToCount: min(64 * 1024, maximumBytes - data.count))
            guard let chunk, !chunk.isEmpty else { break }
            data.append(chunk)
        }
        return LogTail(data: data, device: status.st_dev, inode: status.st_ino)
    }

    private func openLogForAppending(
        _ url: URL,
        expectedIdentity: (dev_t, ino_t)? = nil,
        createOnly: Bool = false
    ) -> FileHandle? {
        let flags = O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        let descriptor = url.path.withCString { path in
            // An absent startup file may only be created exclusively. Never
            // adopt an inode created between observation and this open.
            if createOnly {
                return Darwin.open(path, flags | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
            }
            guard expectedIdentity != nil else { return -1 }
            return Darwin.open(path, flags)
        }
        guard descriptor >= 0 else { return nil }
        var status = stat()
        var named = stat()
        let namedResult = url.path.withCString { Darwin.lstat($0, &named) }
        guard Darwin.fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              status.st_nlink == 1,
              namedResult == 0,
              named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              named.st_dev == status.st_dev,
              named.st_ino == status.st_ino else {
            Darwin.close(descriptor)
            return nil
        }
        if let expectedIdentity,
           (status.st_dev != expectedIdentity.0 ||
            status.st_ino != expectedIdentity.1) {
            Darwin.close(descriptor)
            return nil
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private func installOpenedLogIfNeeded() {
        guard let handle = logfilehandle, let url = logfileurl else { return }
        // Only a failure before ownership (for example a transient FD limit)
        // can be retried. A partial truncate/write quarantines the C sink.
        guard eagle_diagnostic_sink_state() == 1,
              failedInstallAttempts < maximumInstallAttempts else {
            try? handle.close()
            logfilehandle = nil
            return
        }
        let result = url.path.withCString {
            eagle_diagnostic_sink_install(
                handle.fileDescriptor, sinkOwnerToken, pendingSessionReset ? 1 : 0, $0
            )
        }
        if result == 0 {
            pendingSessionReset = false
        } else {
            failedInstallAttempts += 1
            // Keep the pinned identity and pending rotation across recovery.
            // The failed borrowed descriptor must not remain a second writer.
            try? handle.close()
            logfilehandle = nil
        }
    }

    private func reopenlogfileondemand() {
        guard ownsDiagnosticSink else { return }
        fileLock.lock()
        defer { fileLock.unlock() }
        if logfilehandle != nil { return }
        guard eagle_diagnostic_sink_state() == 1,
              failedInstallAttempts < maximumInstallAttempts else { return }
        guard let url = logfileurl else { return }
        let pinnedIdentity: (dev_t, ino_t)?
        if let device = pinnedLogDevice, let inode = pinnedLogInode {
            pinnedIdentity = (device, inode)
        } else {
            // Startup may have failed before any log inode was owned. The
            // first later safe open establishes the identity for this session.
            guard pinnedLogDevice == nil, pinnedLogInode == nil else { return }
            pinnedIdentity = nil
        }
        logfilehandle = openLogForAppending(
            url, expectedIdentity: pinnedIdentity, createOnly: pinnedIdentity == nil
        )
        if pinnedIdentity == nil, let handle = logfilehandle {
            var opened = stat()
            if Darwin.fstat(handle.fileDescriptor, &opened) == 0 {
                pinnedLogDevice = opened.st_dev
                pinnedLogInode = opened.st_ino
            } else {
                try? handle.close()
                logfilehandle = nil
            }
        }
        installOpenedLogIfNeeded()
        refreshFilePersistenceNotice()
    }

    nonisolated private func appendtofile(_ lines: [String]) {
        guard ownsDiagnosticSink else {
            DispatchQueue.main.async { self.refreshFilePersistenceNotice() }
            return
        }
        defer { DispatchQueue.main.async { self.refreshFilePersistenceNotice() } }
        fileLock.lock()
        defer { fileLock.unlock() }
        let filtered = lines.filter { !shouldignore($0) }
        guard !filtered.isEmpty else { return }
        let text = filtered.joined(separator: "\n") + "\n"
        if let data = text.data(using: .utf8) {
            data.withUnsafeBytes { raw in
                if let pointer = raw.baseAddress {
                    _ = eagle_diagnostic_sink_append(pointer, raw.count, 0)
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastFileSync >= 1 {
                _ = eagle_diagnostic_sink_sync()
                lastFileSync = now
            }
        }
    }
}
