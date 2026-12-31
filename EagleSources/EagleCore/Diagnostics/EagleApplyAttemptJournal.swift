import Darwin
import CryptoKit
import Foundation

/// Broad Apply boundaries survive log rotation and a later Prepare. No file I/O
/// occurs inside a renderer call, and a missing journal never blocks Apply.
@MainActor
final class EagleApplyAttemptJournal {
    enum Action: String, Codable { case apply, restore }
    enum Surface: String, Codable { case dockGallery, islandGallery, auraStudio }
    enum Media: String, Codable { case builtIn, remoteStatic, remoteLive, customStatic, customLive, restore }
    enum Engine: String, Codable { case pending, lara, darkSword }
    enum Phase: String, Codable {
        case requested, requestAdmitted, assetsVerified, targetIdentity, nativeCall, nativeReturned, identityChecked, verified
    }

    static let shared = EagleApplyAttemptJournal(
        fileURL: defaultURL(), currentBoot: currentBootIdentifier
    )

    private struct Record: Codable {
        let id: String
        let started: String
        let boot: String
        let appBuild: String
        let executableUUID: String
        let machine: String
        let systemBuild: String
        let action: Action
        let surface: Surface
        let media: Media
        let themeID: String
        let themeVersion: Int?
        var phase: Phase
        var engine: Engine
        var frames: Int?
        var durationMillis: Int?
        var packageDigest: String?
        var nativeResult: Int32?
        var pidMatched: Bool?
        var updated: String
        var finished: String?
        var succeeded: Bool?
    }

    private struct History: Codable {
        let schemaVersion: Int
        var records: [Record]
    }

    private let fileURL: URL?
    private let currentBoot: @MainActor () -> String
    private static let maximumBytes = 16 * 1024
    private static let maximumRecords = 8

    init(fileURL: URL?, currentBoot: @escaping @MainActor () -> String) {
        self.fileURL = fileURL
        self.currentBoot = currentBoot
    }

    func begin(
        action: Action, media: Media, appBuild: String, executableUUID: String,
        machine: String, systemBuild: String, themeID: String = "unknown", themeVersion: Int? = nil,
        surface: Surface = .dockGallery
    ) -> String? {
        // Preserve a damaged/unreadable prior record rather than disguising it
        // as an empty history. This diagnostic failure does not gate the app.
        guard let history = loadOrEmpty() else { return nil }
        let now = timestamp()
        let id = UUID().uuidString
        let record = Record(
            id: id, started: now, boot: bounded(currentBoot()),
            appBuild: bounded(appBuild),
            executableUUID: UUID(uuidString: executableUUID)?.uuidString ?? "unknown",
            machine: bounded(machine), systemBuild: bounded(systemBuild),
            action: action, surface: surface, media: media, themeID: bounded(themeID),
            themeVersion: themeVersion.flatMap { (0...1_000_000).contains($0) ? $0 : nil },
            phase: .requested, engine: .pending,
            frames: nil, durationMillis: nil, packageDigest: nil,
            nativeResult: nil, pidMatched: nil, updated: now, finished: nil, succeeded: nil
        )
        var records = Array(history.records.suffix(Self.maximumRecords - 1))
        records.append(record)
        return write(History(schemaVersion: 1, records: records)) ? id : nil
    }

    func mark(
        _ id: String?, phase: Phase, engine: Engine? = nil,
        frames: Int? = nil, nativeResult: Int32? = nil, pidMatched: Bool? = nil,
        frameDigests: String? = nil, duration: Double? = nil
    ) {
        update(id) { record in
            record.phase = phase
            if let engine { record.engine = engine }
            if let frames, (0...64).contains(frames) { record.frames = frames }
            if let duration, duration.isFinite, (0...60).contains(duration) {
                record.durationMillis = Int((duration * 1000).rounded())
            }
            // Summarize already-verified frame hashes, without opening media
            // again or recording local paths, image bytes or their contents.
            if let frameDigests, !frameDigests.isEmpty, frameDigests.utf8.count <= 4096,
               frameDigests.utf8.count.isMultiple(of: 64),
               frameDigests.allSatisfy({ "0123456789abcdef".contains($0) }) {
                record.packageDigest = SHA256.hash(data: Data(frameDigests.utf8))
                    .map { String(format: "%02x", $0) }.joined()
            }
            if let nativeResult { record.nativeResult = nativeResult }
            if let pidMatched { record.pidMatched = pidMatched }
        }
    }

    func finish(_ id: String?, succeeded: Bool) {
        update(id) { record in
            if succeeded { record.phase = .verified }
            record.finished = timestamp()
            record.succeeded = succeeded
        }
    }

    func diagnosticText() -> String {
        guard let history = loadOrEmpty() else {
            return "Apply checkpoints: unavailable (storage missing, unreadable or invalid)"
        }
        guard !history.records.isEmpty else { return "Apply checkpoints: none" }
        let boot = bounded(currentBoot())
        let lines = history.records.map { record -> String in
            let outcome: String
            if record.finished != nil { outcome = "returned; verified=\(record.succeeded == true)" }
            else if boot == "unknown" || record.boot == "unknown" { outcome = "unfinished; boot comparison unavailable" }
            else if boot != record.boot { outcome = "unfinished across a boot change" }
            else { outcome = "unfinished-on-current-boot" }
            return """
              attempt: \(record.id)
              surface: \(record.surface.rawValue) action=\(record.action.rawValue) media=\(record.media.rawValue)
              theme: \(record.themeID) version=\(record.themeVersion.map(String.init) ?? "unknown")
              app: \(record.appBuild) executable=\(record.executableUUID)
              device/build: \(record.machine) / \(record.systemBuild)
              phase: \(record.phase.rawValue) engine=\(record.engine.rawValue) frames=\(record.frames.map(String.init) ?? "unknown")
              media: pixels=\((record.frames ?? 0) > 0 ? (record.surface == .dockGallery ? "1146x318" : "1200x500") : "not-receipted") durationMs=\(record.durationMillis.map(String.init) ?? "unknown") receiptSummary=\(record.packageDigest ?? "none")
              native result: \(record.nativeResult.map(String.init) ?? "not-returned") pidMatch=\(record.pidMatched.map(String.init) ?? "unknown")
              outcome: \(outcome)
              started: \(record.started) updated: \(record.updated)
            """
        }
        return "Apply checkpoints (last \(history.records.count); no automatic retry):\n" + lines.joined(separator: "\n\n")
    }

    private func update(_ id: String?, _ change: (inout Record) -> Void) {
        guard let id, var history = loadOrEmpty(),
              let index = history.records.firstIndex(where: { $0.id == id }),
              history.records[index].finished == nil else { return }
        change(&history.records[index])
        history.records[index].updated = timestamp()
        _ = write(history)
    }

    private func loadOrEmpty() -> History? {
        guard let fileURL else { return nil }
        var named = stat()
        let result = fileURL.path.withCString { Darwin.lstat($0, &named) }
        if result < 0 {
            guard errno == ENOENT else { return nil }
            return History(schemaVersion: 1, records: [])
        }
        guard let data = EaglePrepareAttemptJournal.readJournalData(at: fileURL, maximumBytes: Self.maximumBytes),
              let history = try? JSONDecoder().decode(History.self, from: data),
              history.schemaVersion == 1, history.records.count <= Self.maximumRecords,
              Set(history.records.map(\.id)).count == history.records.count,
              history.records.allSatisfy({
                  UUID(uuidString: $0.id) != nil && $0.boot.utf8.count <= 48 &&
                  $0.appBuild.utf8.count <= 48 && $0.machine.utf8.count <= 48 &&
                  $0.systemBuild.utf8.count <= 48 &&
                  $0.themeID.utf8.count <= 48 &&
                  ($0.themeVersion == nil || (0...1_000_000).contains($0.themeVersion!)) &&
                  ($0.durationMillis == nil || (0...60_000).contains($0.durationMillis!)) &&
                  ($0.packageDigest == nil || ($0.packageDigest!.utf8.count == 64 &&
                      $0.packageDigest!.allSatisfy({ "0123456789abcdef".contains($0) }))) &&
                  $0.started.utf8.count <= 40 && $0.updated.utf8.count <= 40 &&
                  ($0.finished?.utf8.count ?? 0) <= 40 &&
                  (($0.finished == nil) == ($0.succeeded == nil)) &&
                  ($0.executableUUID == "unknown" || UUID(uuidString: $0.executableUUID) != nil) &&
                  ($0.frames == nil || (0...64).contains($0.frames!))
              }) else { return nil }
        return history
    }

    private func write(_ history: History) -> Bool {
        guard let fileURL else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(history), data.count <= Self.maximumBytes else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.synchronize()
            return true
        } catch { return false }
    }

    private static func defaultURL() -> URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: false)
            .appendingPathComponent("EagleApplyState", isDirectory: true)
            .appendingPathComponent("attempts.json")
    }

    private static func currentBootIdentifier() -> String {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return "unknown" }
        return "\(boot.tv_sec).\(boot.tv_usec)"
    }

    private func bounded(_ value: String) -> String {
        let result = String(value.prefix(48).filter {
            $0.isASCII && ($0.isLetter || $0.isNumber || ".-_,".contains($0))
        })
        return result.isEmpty ? "unknown" : result
    }

    private func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
