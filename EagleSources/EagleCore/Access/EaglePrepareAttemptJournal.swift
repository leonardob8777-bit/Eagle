import Darwin
import Foundation

/// A tiny, crash-resilient breadcrumb written only at broad Prepare boundaries.
/// It never observes progress and never performs I/O inside DarkSword's race.
enum EaglePrepareAttemptJournal {
    enum BeginResult {
        case started(String)
        case alreadyRecorded
        case unavailable
    }

    enum Stage: String, Codable {
        case armed
        case offsetsInitialized
        case darkSwordRunning
        case darkSwordReady
        case compatibilityDataRunning
        case compatibilityDataReady
        case sandboxOpening
        case completed
        case failed
    }

    private struct Record: Codable {
        let schemaVersion: Int
        let attemptID: String
        let startedAt: String
        let bootIdentifier: String
        let machine: String
        let systemVersion: String
        let systemBuild: String
        let appBuild: String
        let route: String
        var stage: Stage
        var detail: String?
        var updatedAt: String
        var completedAt: String?
    }

    private struct History: Codable {
        let schemaVersion: Int
        let records: [Record]
    }

    private enum HistoryRead {
        case available([Record])
        case unavailable
    }

    private static let lock = NSLock()
    private static let maximumRecordBytes = 64 * 1024
    private static let maximumHistoryCount = 8
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static func begin(
        route: String,
        machine: String,
        systemBuild: String
    ) -> BeginResult {
        lock.lock()
        defer { lock.unlock() }

        let now = timestamp()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        if let url = journalURL(),
           FileManager.default.fileExists(atPath: url.path) {
            guard let existing = load() else { return .unavailable }
            if existing.route == route,
               existing.machine == machine,
               existing.systemBuild == systemBuild {
                return .alreadyRecorded
            }
        }
        let record = Record(
            schemaVersion: 1,
            attemptID: UUID().uuidString,
            startedAt: now,
            bootIdentifier: bootIdentifier(),
            machine: machine,
            systemVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            systemBuild: systemBuild,
            appBuild: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String ?? "unknown",
            route: route,
            stage: .armed,
            detail: nil,
            updatedAt: now,
            completedAt: nil
        )

        guard write(record) else { return .unavailable }
        return .started(record.attemptID)
    }

    /// Starts the latest public Prepare attempt, preserving the preceding
    /// checkpoint first. A successful retry must not erase an interrupted
    /// attempt. This adds no progress observer or native-phase I/O.
    static func beginLatest(
        route: String,
        machine: String,
        systemBuild: String
    ) -> String? {
        lock.lock()
        defer { lock.unlock() }

        // Preserve existing evidence if it cannot be read or archived. A nil
        // diagnostic token does not change the caller's Prepare admission.
        guard archiveLatestIfPresent() else { return nil }
        let now = timestamp()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let record = Record(
            schemaVersion: 1,
            attemptID: UUID().uuidString,
            startedAt: now,
            bootIdentifier: bootIdentifier(),
            machine: machine,
            systemVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            systemBuild: systemBuild,
            appBuild: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String ?? "unknown",
            route: route,
            stage: .armed,
            detail: nil,
            updatedAt: now,
            completedAt: nil
        )
        return write(record) ? record.attemptID : nil
    }

    static func mark(
        _ attemptID: String?,
        stage: Stage,
        detail: String? = nil
    ) {
        guard let attemptID else { return }
        lock.lock()
        defer { lock.unlock() }

        guard var record = load(), record.attemptID == attemptID else { return }
        record.stage = stage
        record.detail = detail
        record.updatedAt = timestamp()
        _ = write(record)
    }

    static func finish(
        _ attemptID: String?,
        succeeded: Bool,
        detail: String? = nil
    ) {
        guard let attemptID else { return }
        lock.lock()
        defer { lock.unlock() }

        guard var record = load(), record.attemptID == attemptID else { return }
        let now = timestamp()
        record.stage = succeeded ? .completed : .failed
        record.detail = detail
        record.updatedAt = now
        record.completedAt = now
        _ = write(record)
    }

    /// A kernel-stage lab attempt is deliberately one-shot for an exact
    /// device/build. Even a completed attempt stays locked: another physical
    /// kernel test requires a separately prepared research build.
    static func hasRecordedAttempt(
        route: String,
        machine: String,
        systemBuild: String
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let record = load() else { return false }
        return record.route == route &&
            record.machine == machine &&
            record.systemBuild == systemBuild
    }

    static func diagnosticText() -> String {
        lock.lock()
        defer { lock.unlock() }

        let currentBootIdentifier = bootIdentifier()
        let latest = load()
        let text = latest.map {
            diagnosticText(for: $0, heading: "Last Prepare checkpoint:",
                           currentBootIdentifier: currentBootIdentifier)
        } ?? "Last Prepare checkpoint: none"
        switch loadHistory() {
        case .available(let records):
            let previous = records.filter { $0.attemptID != latest?.attemptID }
            guard !previous.isEmpty else { return text }
            return text + "\n\nPrevious Prepare checkpoints (oldest first, at most 8):\n" +
                previous.map {
                    diagnosticText(for: $0, heading: "Previous Prepare checkpoint:",
                                   currentBootIdentifier: currentBootIdentifier)
                }.joined(separator: "\n\n")
        case .unavailable:
            return text + "\n\nPrevious Prepare checkpoints: unavailable; stored history preserved"
        }
    }

    private static func diagnosticText(
        for record: Record, heading: String, currentBootIdentifier: String
    ) -> String {
        let storedBootKnown = record.bootIdentifier != "unknown"
        let currentBootKnown = currentBootIdentifier != "unknown"
        let outcome: String
        if record.completedAt != nil {
            outcome = "finished"
        } else if !storedBootKnown || !currentBootKnown {
            outcome = "unfinished; boot comparison unavailable"
        } else if record.bootIdentifier != currentBootIdentifier {
            outcome = "interrupted after this checkpoint across a boot change"
        } else {
            outcome = "unfinished-on-current-boot"
        }

        return """
        \(heading)
          attempt: \(record.attemptID)
          route: \(record.route)
          device/build: \(record.machine) / \(record.systemBuild)
          app build: \(record.appBuild)
          last checkpoint: \(record.stage.rawValue)
          outcome: \(outcome)
          started: \(record.startedAt)
          updated: \(record.updatedAt)
          detail: \(record.detail ?? "none")
        """
    }

    /// Called only before arming a new public attempt, under the same lock.
    /// The private one-shot journal's begin/read/mark semantics are unchanged.
    private static func archiveLatestIfPresent() -> Bool {
        guard let url = journalURL(), let present = itemPresent(at: url) else { return false }
        guard present else { return true }
        guard let record = load(), record.schemaVersion == 1,
              UUID(uuidString: record.attemptID) != nil,
              case .available(var records) = loadHistory() else { return false }
        records.removeAll { $0.attemptID == record.attemptID }
        records.append(record)
        if records.count > maximumHistoryCount {
            records.removeFirst(records.count - maximumHistoryCount)
        }
        return writeHistory(History(schemaVersion: 1, records: records))
    }

    private static func itemPresent(at url: URL) -> Bool? {
        var status = stat()
        let result = url.path.withCString { Darwin.lstat($0, &status) }
        if result == 0 { return true }
        return errno == ENOENT ? false : nil
    }

    private static func historyURL(createDirectory: Bool = false) -> URL? {
        journalURL(createDirectory: createDirectory)?
            .deletingLastPathComponent()
            .appendingPathComponent("previous-attempts.json")
    }

    private static func loadHistory() -> HistoryRead {
        guard let url = historyURL(), let present = itemPresent(at: url) else { return .unavailable }
        guard present else { return .available([]) }
        guard let data = readJournalData(at: url, maximumBytes: maximumRecordBytes),
              let history = try? JSONDecoder().decode(History.self, from: data),
              history.schemaVersion == 1, history.records.count <= maximumHistoryCount,
              history.records.allSatisfy({ $0.schemaVersion == 1 && UUID(uuidString: $0.attemptID) != nil }),
              Set(history.records.map(\.attemptID)).count == history.records.count else {
            return .unavailable
        }
        return .available(history.records)
    }

    private static func writeHistory(_ history: History) -> Bool {
        guard let url = historyURL(createDirectory: true),
              let data = try? encoder.encode(history), data.count <= maximumRecordBytes else {
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            let descriptor = url.path.withCString {
                Darwin.open($0, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            }
            guard descriptor >= 0 else { return false }
            defer { Darwin.close(descriptor) }
            var status = stat()
            guard Darwin.fstat(descriptor, &status) == 0,
                  status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  status.st_nlink == 1, status.st_size == Int64(data.count),
                  Darwin.fsync(descriptor) == 0 else { return false }
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
            return readJournalData(at: url, maximumBytes: maximumRecordBytes) == data
        } catch {
            return false
        }
    }

    private static func load() -> Record? {
        guard let url = journalURL(),
              let data = readJournalData(at: url, maximumBytes: maximumRecordBytes) else {
            return nil
        }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    /// The journal is tiny. Read only a complete regular file from the opened
    /// descriptor so a damaged or replaced pathname cannot force a large load.
    static func readJournalData(at url: URL, maximumBytes: Int) -> Data? {
        guard maximumBytes > 0 else { return nil }
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }

        var original = stat()
        guard Darwin.fstat(descriptor, &original) == 0,
              original.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              original.st_nlink == 1,
              original.st_size > 0,
              original.st_size <= Int64(maximumBytes) else { return nil }
        let length = Int(original.st_size)
        var bytes = [UInt8](repeating: 0, count: length)
        var offset = 0
        while offset < length {
            let count = bytes.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress!.advanced(by: offset), length - offset)
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            offset += count
        }
        var extra: UInt8 = 0
        guard Darwin.read(descriptor, &extra, 1) == 0 else { return nil }
        var current = stat()
        guard Darwin.fstat(descriptor, &current) == 0,
              current.st_dev == original.st_dev,
              current.st_ino == original.st_ino,
              current.st_size == original.st_size else { return nil }
        return Data(bytes)
    }

    private static func write(_ record: Record) -> Bool {
        guard let url = journalURL(createDirectory: true),
              let data = try? encoder.encode(record),
              data.count <= maximumRecordBytes else {
            return false
        }

        do {
            try data.write(to: url, options: .atomic)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.synchronize()
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
            return true
        } catch {
            return false
        }
    }

    private static func journalURL(createDirectory: Bool = false) -> URL? {
        let manager = FileManager.default
        guard let documents = try? manager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: createDirectory
        ) else {
            return nil
        }

        let folder = documents.appendingPathComponent(
            "EaglePrepareState",
            isDirectory: true
        )
        if createDirectory {
            try? manager.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [
                    .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
                ]
            )
        }
        return folder.appendingPathComponent("last-attempt.json")
    }

    private static func bootIdentifier() -> String {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        let result = withUnsafeMutablePointer(to: &bootTime) { pointer in
            sysctlbyname("kern.boottime", pointer, &size, nil, 0)
        }
        guard result == 0 else { return "unknown" }
        return "\(bootTime.tv_sec).\(bootTime.tv_usec)"
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
