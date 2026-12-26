import Darwin
import Foundation

/// Durable checkpoints for the isolated Terminus check. No journal I/O is
/// performed between native entry and cleanup: an unfinished record therefore
/// identifies a check that did not report complete cleanup.
nonisolated enum EagleTerminusAttemptJournal {
    nonisolated enum Kind: Equatable, Sendable {
        case kernel
        case remote
    }

    private struct Attempt: Codable {
        let identifier: String
        let machine: String
        let systemBuild: String
        let iosVersion: String?
        let exactProfile: Bool?
        let startedAt: String
        let bootIdentifier: String
        var stage: String?
        var finishedAt: String?
        var outcome: String?
        var detail: String?
    }

    private struct Archive: Codable {
        let schemaVersion: Int
        var attempts: [Attempt]
    }

    private static let lock = NSLock()
    private static let maximumBytes = 16 * 1024
    private static let retainedAttempts = 4
    private static func filename(for kind: Kind) -> String {
        switch kind {
        case .kernel: "last-terminus-attempts.json"
        case .remote: "last-terminus-remote-attempts.json"
        }
    }

    /// Returns nil if the checkpoint cannot be persisted. An unreadable old
    /// checkpoint is preserved instead of silently replacing crash evidence.
    static func begin(
        profile: EagleTerminusProfile,
        at directory: URL? = nil,
        kind: Kind = .kernel
    ) -> String? {
        begin(machine: profile.machine, systemBuild: profile.systemBuild,
              iosVersion: nil, exactProfile: true, at: directory, kind: kind)
    }

    /// Record an iOS 27 diagnostic even when the target is absent from the
    /// pinned upstream table. The native engine makes its own exact-target
    /// decision; this checkpoint preserves the device/build and that result.
    static func begin(
        context: EagleAccessContext,
        at directory: URL? = nil,
        kind: Kind = .kernel
    ) -> String? {
        guard context.version.majorVersion == 27 else { return nil }
        let version = context.version
        let iosVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return begin(
            machine: context.machine,
            systemBuild: context.systemBuild ?? "unknown",
            iosVersion: iosVersion,
            exactProfile: EagleTerminusProfile.resolve(for: context) != nil,
            at: directory, kind: kind
        )
    }

    private static func begin(
        machine: String, systemBuild: String, iosVersion: String?,
        exactProfile: Bool, at directory: URL?, kind: Kind
    ) -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard let folder = storageDirectory(override: directory, create: true) else { return nil }
        let url = folder.appendingPathComponent(filename(for: kind))
        let existing = load(at: url)
        if FileManager.default.fileExists(atPath: url.path), existing == nil {
            return nil
        }
        var archive = existing ?? Archive(schemaVersion: 1, attempts: [])
        guard archive.schemaVersion == 1 else { return nil }

        let identifier = UUID().uuidString
        archive.attempts.append(Attempt(
            identifier: identifier,
            machine: singleLine(machine, limit: 80).isEmpty
                ? "unknown" : singleLine(machine, limit: 80),
            systemBuild: singleLine(systemBuild, limit: 80).isEmpty
                ? "unknown" : singleLine(systemBuild, limit: 80),
            iosVersion: iosVersion,
            exactProfile: exactProfile,
            startedAt: timestamp(),
            bootIdentifier: bootIdentifier(),
            stage: "started",
            finishedAt: nil,
            outcome: nil,
            detail: nil
        ))
        if archive.attempts.count > retainedAttempts {
            archive.attempts.removeFirst(archive.attempts.count - retainedAttempts)
        }
        return write(archive, to: url) ? identifier : nil
    }

    /// Call only after native cleanup has returned. An unknown or previously
    /// finished identifier cannot change another attempt's result.
    static func mark(
        _ id: String?, stage: String, at directory: URL? = nil,
        kind: Kind = .kernel
    ) {
        guard let id else { return }
        lock.lock()
        defer { lock.unlock() }

        guard let folder = storageDirectory(override: directory, create: false) else { return }
        let url = folder.appendingPathComponent(filename(for: kind))
        guard var archive = load(at: url), archive.schemaVersion == 1,
              let index = archive.attempts.lastIndex(where: { $0.identifier == id }),
              archive.attempts[index].finishedAt == nil else { return }
        archive.attempts[index].stage = singleLine(stage, limit: 80)
        _ = write(archive, to: url)
    }

    static func finish(
        _ id: String?, outcome: String, detail: String?, at directory: URL? = nil,
        kind: Kind = .kernel
    ) {
        guard let id else { return }
        lock.lock()
        defer { lock.unlock() }

        guard let folder = storageDirectory(override: directory, create: false) else { return }
        let url = folder.appendingPathComponent(filename(for: kind))
        guard var archive = load(at: url), archive.schemaVersion == 1,
              let index = archive.attempts.lastIndex(where: { $0.identifier == id }),
              archive.attempts[index].finishedAt == nil else { return }
        archive.attempts[index].finishedAt = timestamp()
        let safeOutcome = singleLine(outcome, limit: 80)
        archive.attempts[index].outcome = safeOutcome.isEmpty ? "unknown" : safeOutcome
        archive.attempts[index].detail = detail.map { singleLine($0, limit: 360) }
        _ = write(archive, to: url)
    }

    /// Includes the latest four bounded records so a later retry does not
    /// erase the evidence of an earlier interrupted device attempt.
    static func latestSummary(
        at directory: URL? = nil, kind: Kind = .kernel
    ) -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard let folder = storageDirectory(override: directory, create: false) else { return nil }
        let url = folder.appendingPathComponent(filename(for: kind))
        guard let archive = load(at: url), archive.schemaVersion == 1 else {
            return FileManager.default.fileExists(atPath: url.path)
                ? "Terminus \(kind == .remote ? "remote" : "kernel") attempt journal: unreadable; preserve the file for diagnosis"
                : nil
        }
        guard !archive.attempts.isEmpty else { return nil }
        let currentBoot = bootIdentifier()
        let records = archive.attempts.reversed().enumerated().map { position, attempt in
            let state: String
            if let outcome = attempt.outcome, attempt.finishedAt != nil {
                state = outcome
            } else if currentBoot == "unknown" || attempt.bootIdentifier == "unknown" {
                state = "unfinished; boot comparison unavailable"
            } else if attempt.bootIdentifier != currentBoot {
                state = "interrupted across a boot change; cleanup unconfirmed"
            } else {
                state = "unfinished on current boot; cleanup unconfirmed"
            }
            return """
              \(position == 0 ? "latest" : "previous") attempt: \(attempt.identifier)
                device/build: \(attempt.machine) / \(attempt.systemBuild)
                iOS: \(attempt.iosVersion ?? "not recorded")
                upstream exact profile: \(attempt.exactProfile.map { $0 ? "yes" : "no" } ?? "not recorded")
                started: \(attempt.startedAt)
                stage: \(attempt.stage ?? "unknown")
                finished: \(attempt.finishedAt ?? "none")
                outcome: \(state)
                detail: \(attempt.detail ?? "none")
            """
        }
        return "Terminus \(kind == .remote ? "remote" : "kernel check") checkpoints:\n" + records.joined(separator: "\n")
    }

    /// A crash or failed teardown on this boot must not start another native
    /// session. A reboot changes the kernel state, while preserving the old
    /// checkpoint for the next exported report.
    static func hasUnfinishedCurrentBoot(
        at directory: URL? = nil, kind: Kind = .kernel
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let folder = storageDirectory(override: directory, create: false) else {
            return false
        }
        let url = folder.appendingPathComponent(filename(for: kind))
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let archive = load(at: url), archive.schemaVersion == 1 else { return true }
        let currentBoot = bootIdentifier()
        return archive.attempts.contains {
            $0.finishedAt == nil &&
                (currentBoot == "unknown" || $0.bootIdentifier == "unknown" ||
                 $0.bootIdentifier == currentBoot)
        }
    }

    private static func storageDirectory(override: URL?, create: Bool) -> URL? {
        if let override {
            if create {
                try? FileManager.default.createDirectory(
                    at: override, withIntermediateDirectories: true
                )
            }
            return override
        }
        guard let support = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: create
        ) else { return nil }
        let folder = support.appendingPathComponent("EagleTerminusState", isDirectory: true)
        if create {
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true
                )
            } catch { return nil }
        }
        return folder
    }

    private static func load(at url: URL) -> Archive? {
        guard let data = readBounded(at: url),
              let archive = try? JSONDecoder().decode(Archive.self, from: data),
              archive.attempts.count <= retainedAttempts else { return nil }
        return archive
    }

    private static func readBounded(at url: URL) -> Data? {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1,
              info.st_size > 0,
              info.st_size <= Int64(maximumBytes) else { return nil }
        let length = Int(info.st_size)
        var bytes = [UInt8](repeating: 0, count: length)
        var position = 0
        while position < length {
            let count = bytes.withUnsafeMutableBytes { buffer in
                Darwin.read(descriptor, buffer.baseAddress!.advanced(by: position), length - position)
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            position += count
        }
        var extra: UInt8 = 0
        guard Darwin.read(descriptor, &extra, 1) == 0 else { return nil }
        return Data(bytes)
    }

    private static func write(_ archive: Archive, to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(archive),
              !data.isEmpty, data.count <= maximumBytes else { return false }
        do {
            try data.write(to: url, options: .atomic)
            #if os(iOS)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
            #endif
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.synchronize()
            let folderFD = url.deletingLastPathComponent().path.withCString {
                Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            }
            if folderFD >= 0 {
                defer { _ = Darwin.close(folderFD) }
                _ = Darwin.fsync(folderFD)
            }
            return true
        } catch {
            return false
        }
    }

    private static func singleLine(_ text: String, limit: Int) -> String {
        let cleaned = text.filter { character in
            character.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) &&
                    $0.value != 0x2028 && $0.value != 0x2029
            }
        }
        return String(cleaned.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private static func bootIdentifier() -> String {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        let result = withUnsafeMutablePointer(to: &bootTime) {
            sysctlbyname("kern.boottime", $0, &size, nil, 0)
        }
        return result == 0 ? "\(bootTime.tv_sec).\(bootTime.tv_usec)" : "unknown"
    }
}
