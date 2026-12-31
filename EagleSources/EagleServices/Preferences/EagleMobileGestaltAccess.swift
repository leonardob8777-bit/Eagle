import Foundation
import CoreFoundation

/// Access boundary used by the MobileGestalt screen. Document editing, backup
/// selection and user confirmation remain in the feature during this cut.
@MainActor
struct EagleMobileGestaltAccess {
    typealias WriteResult = (ok: Bool, message: String)
    private static let islandSuppressionKey = "SBSuppressDynamicIslandCompletely"
    private static let islandPreferencePaths = [
        "/var/Managed Preferences/mobile/com.apple.springboard.plist",
        "/private/var/mobile/Library/Preferences/com.apple.springboard.plist",
        "/var/Managed Preferences/mobile/.GlobalPreferences.plist",
        "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist"
    ]

    private struct IslandSnapshot {
        let path: String
        let previous: Data?
        var dictionary: [String: Any]
        let stored: Bool?
    }

    private struct IslandWrite {
        let path: String
        let previous: Data?
        let desired: Data
    }

    private struct IslandIssue: Error { let message: String }

    nonisolated enum IslandDocument: Sendable {
        case present(Data)
        case missing
        case unreadable
    }

    nonisolated enum GlobalStyleKey: String, CaseIterable, Sendable {
        case solariumForceFallback = "SolariumForceFallback"
        case uiSolariumForceFallback = "UISolariumForceFallback"
        case disableGlassDock = "SBDisableGlassDock"
        case disallowGlassButtons = "SBDisallowGlassButtons"
        case disallowGlassLockScreen = "SBDisallowGlassLockScreen"
        case swiftUIDisableSolarium = "com.apple.SwiftUI.DisableSolarium"
    }

    nonisolated enum GlobalStyleValue: Equatable, Sendable {
        case boolean(Bool)
        case absent
        case invalid

        fileprivate var diagnosticValue: String {
            switch self {
            case .boolean(let value): return value ? "true" : "false"
            case .absent: return "\"absent\""
            case .invalid: return "\"invalid\""
            }
        }
    }

    nonisolated enum GlobalStyleDomain: String, CaseIterable, Sendable {
        case managed
        case standard

        fileprivate var path: String {
            switch self {
            case .managed: return "/var/Managed Preferences/mobile/.GlobalPreferences.plist"
            case .standard: return "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist"
            }
        }
    }

    nonisolated enum GlobalStyleDocument: String, Sendable {
        case present
        case missing
        case unreadable
        case invalid
    }

    nonisolated struct GlobalStyleReading: Sendable {
        let domain: GlobalStyleDomain
        let document: GlobalStyleDocument
        let values: [GlobalStyleKey: GlobalStyleValue]

        fileprivate var diagnosticLine: String {
            let filtered = GlobalStyleKey.allCases.map { key in
                "\"\(key.rawValue)\":\((values[key] ?? .invalid).diagnosticValue)"
            }.joined(separator: ",")
            return "domain=\(domain.rawValue) document=\(document.rawValue) values={\(filtered)}"
        }
    }

    nonisolated struct GlobalStyleReport: Sendable {
        let readings: [GlobalStyleReading]

        var diagnosticLines: [String] { readings.map(\.diagnosticLine) }
        var isComplete: Bool {
            readings.allSatisfy { $0.document == .present || $0.document == .missing }
        }
    }

    /// Captured on MainActor, read on the caller's worker. Only filtered values
    /// leave the local autorelease pool, and its reservation ends before return.
    nonisolated struct GlobalStyleReader: Sendable {
        private let snapshot: EagleFileBrowserReadSnapshot
        private let sandboxReady: Bool

        init(snapshot: EagleFileBrowserReadSnapshot, sandboxReady: Bool) {
            self.snapshot = snapshot
            self.sandboxReady = sandboxReady
        }

        func read() -> GlobalStyleReport {
            let unavailable = GlobalStyleReport(readings: GlobalStyleDomain.allCases.map {
                Self.reading(domain: $0, document: .unreadable, value: .invalid)
            })
            guard sandboxReady else { return unavailable }
            return snapshot.withCurrentNativeSession(failure: unavailable) {
                autoreleasepool {
                    GlobalStyleReport(readings: GlobalStyleDomain.allCases.map { domain in
                        switch EagleMobileGestaltAccess.readIslandDocument(
                            path: domain.path,
                            maximumSize: EaglePropertyListService.maximumDocumentBytes,
                            snapshot: snapshot
                        ) {
                        case .missing:
                            return Self.reading(domain: domain, document: .missing, value: .absent)
                        case .unreadable:
                            return Self.reading(domain: domain, document: .unreadable, value: .invalid)
                        case .present(let data):
                            guard let root = try? PropertyListSerialization.propertyList(
                                from: data, options: [], format: nil
                            ), let dictionary = root as? [String: Any] else {
                                return Self.reading(domain: domain, document: .invalid, value: .invalid)
                            }
                            let values = Dictionary(uniqueKeysWithValues: GlobalStyleKey.allCases.map { key in
                                let value: GlobalStyleValue
                                if let raw = dictionary[key.rawValue] {
                                    if let number = raw as? NSNumber,
                                       CFGetTypeID(number) == CFBooleanGetTypeID() {
                                        value = .boolean(number.boolValue)
                                    } else {
                                        value = .invalid
                                    }
                                } else {
                                    value = .absent
                                }
                                return (key, value)
                            })
                            return GlobalStyleReading(domain: domain, document: .present, values: values)
                        }
                    })
                }
            }
        }

        private static func reading(
            domain: GlobalStyleDomain, document: GlobalStyleDocument, value: GlobalStyleValue
        ) -> GlobalStyleReading {
            GlobalStyleReading(
                domain: domain, document: document,
                values: Dictionary(uniqueKeysWithValues: GlobalStyleKey.allCases.map { ($0, value) })
            )
        }
    }

    /// One explicit Island action keeps its reader, writer and native
    /// generation for snapshot, readback and recovery. Other Gestalt files
    /// retain their existing access and fallback policy.
    struct IslandSession {
        let document: (_ path: String, _ maximumSize: Int) -> IslandDocument
        let overwrite: (_ path: String, _ data: Data) -> WriteResult
        let begin: () -> Bool
        let end: () -> Void

        func perform<Result>(failure: Result, _ operation: () -> Result) -> Result {
            guard begin() else { return failure }
            defer { end() }
            return operation()
        }
    }

    let overwrite: (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    let read: (_ path: String, _ maximumSize: Int) -> Data?
    let respring: () -> Void
    private let islandSession: () -> IslandSession

    init(
        overwrite: @escaping (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult,
        read: @escaping (_ path: String, _ maximumSize: Int) -> Data?,
        respring: @escaping () -> Void,
        islandSession: (() -> IslandSession)? = nil
    ) {
        self.overwrite = overwrite
        self.read = read
        self.respring = respring
        self.islandSession = islandSession ?? {
            IslandSession(
                document: { path, maximumSize in
                    if let data = read(path, maximumSize) {
                        guard !data.isEmpty, data.count <= maximumSize else { return .unreadable }
                        return .present(data)
                    }
                    return Self.localIslandAbsence(path: path)
                },
                overwrite: { overwrite($0, $1, true) },
                begin: { true }, end: {}
            )
        }
    }

    func writeCache(path: String, data: Data) -> WriteResult {
        // MobileGestalt's existing write policy deliberately excludes VFS.
        overwrite(path, data, false)
    }

    func readCompleteCache(path: String, maximumSize: Int) -> Data? {
        read(path, maximumSize)
    }

    func writeVerifiedCache(
        path: String, previous: Data, desired: Data, maximumSize: Int
    ) -> EagleVerifiedFileTransaction.Outcome {
        EagleVerifiedFileTransaction.run(
            previous: previous,
            desired: desired,
            write: { overwrite(path, $0, false).ok },
            read: { read(path, maximumSize) }
        )
    }

    func getPreference(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        if key == Self.islandSuppressionKey {
            let result = readIslandSuppression(path: path)
            return (result.ok, result.message, result.value)
        }
        return EaglePropertyListService.get(path: path, key: key)
    }

    func readIslandSuppression(path: String) -> (ok: Bool, message: String, value: Bool?) {
        let session = islandSession()
        return session.perform(failure: (false, "The Island preferences are not currently accessible.", nil)) {
            do {
                let documents = try islandSnapshots(path: path, session: session)
                let recorded = documents.contains { $0.stored == true }
                return (true, recorded ? "An Island suppression preference is recorded as on; its visible effect is unverified." :
                    "No Island suppression preference is on in the verified documents.", recorded)
            } catch let issue as IslandIssue {
                return (false, issue.message, nil)
            } catch {
                return (false, "Could not read the Island preferences. The saved setting is unknown.", nil)
            }
        }
    }

    func setPreference(
        path: String,
        key: (key: String, value: Any?),
        force: Bool = false
    ) -> WriteResult {
        EaglePropertyListService.set(path: path, key: key, force: force) { path, data in
            // The ancillary preference toggles retain the ordinary fallback.
            overwrite(path, data, true)
        }
    }

    /// Gestalt exposes the same Island setting as Hide Island & Dock Background. Preserve
    /// the complete prior plist and require exact readback before reporting
    /// success; an accepted VFS write alone is not evidence of a saved value.
    func setVerifiedIslandSuppression(path: String, enabled: Bool) -> WriteResult {
        let session = islandSession()
        return session.perform(failure: (false, "The Island preferences are not currently accessible; nothing was changed.")) {
            setVerifiedIslandSuppression(path: path, enabled: enabled, session: session)
        }
    }

    private func setVerifiedIslandSuppression(
        path: String, enabled: Bool, session: IslandSession
    ) -> WriteResult {
        let documents: [IslandSnapshot]
        var writes: [IslandWrite] = []
        do {
            documents = try islandSnapshots(path: path, session: session)
            let requested = Self.normalizedIslandPath(path)
            for document in documents {
                let isRequested = Self.normalizedIslandPath(document.path) == requested
                guard enabled ? isRequested || document.stored != nil : document.stored != nil else { continue }
                if enabled && document.stored == true { continue }
                if enabled, document.previous == nil, documents.count > 1,
                   requested != Self.normalizedIslandPath(Self.islandPreferencePaths[0]) {
                    throw IslandIssue(message: "An alternate Island preference domain is absent; it was not created.")
                }
                var dictionary = document.dictionary
                if enabled { dictionary[Self.islandSuppressionKey] = true }
                else { dictionary.removeValue(forKey: Self.islandSuppressionKey) }
                let desired = try EaglePropertyListService.validatedOverwriteData(dictionary, targetPath: document.path)
                if desired != document.previous {
                    writes.append(IslandWrite(path: document.path, previous: document.previous, desired: desired))
                }
            }
        } catch let issue as IslandIssue {
            return (false, issue.message)
        } catch {
            return (false, "The Island preferences could not be validated; nothing was changed.")
        }
        if writes.isEmpty {
            if enabled { return (true, "Island setting already enabled.") }
            return (true, "Island setting already has its original value.")
        }
        // Existing documents are updated first. A confirmed-missing primary
        // domain may retain the old explicit ON creation behavior, but absence
        // cannot be recreated through this overwrite-only access boundary.
        writes = writes.filter { $0.previous != nil } + writes.filter { $0.previous == nil }
        guard documents.allSatisfy({ islandDocumentMatches($0.previous, path: $0.path, session: session) }) else {
            return (false, "The Island preferences changed before writing; nothing was changed.")
        }
        var attempted: [IslandWrite] = []
        do {
            for write in writes {
                guard islandDocumentMatches(write.previous, path: write.path, session: session) else {
                    throw IslandIssue(message: "The Island preferences changed before writing.")
                }
                attempted.append(write) // A denied write may still have changed bytes.
                let accepted = session.overwrite(write.path, write.desired).ok
                let verified = islandDocumentMatches(write.desired, path: write.path, session: session)
                guard accepted && verified else { throw IslandIssue(message: "The Island setting was not saved.") }
            }
            guard documents.allSatisfy({ document in
                let expected = writes.first(where: { $0.path == document.path })?.desired ?? document.previous
                return islandDocumentMatches(expected, path: document.path, session: session)
            }) else { throw IslandIssue(message: "Final Island preference verification failed.") }
            return (true, "Island setting written and verified.")
        } catch {
            var recovered = true
            var recoveryNeeded = false
            for write in attempted.reversed() {
                guard let previous = write.previous else {
                    // Do not synthesize an empty plist or delete a newly
                    // created domain to claim an exact restoration of absence.
                    recovered = false
                    continue
                }
                if islandDocumentMatches(previous, path: write.path, session: session) { continue }
                recoveryNeeded = true
                _ = session.overwrite(write.path, previous)
                // Readback is required even when the rollback writer says no.
                let verified = islandDocumentMatches(previous, path: write.path, session: session)
                recovered = verified && recovered
            }
            for write in attempted {
                guard let previous = write.previous else { recovered = false; continue }
                let verified = islandDocumentMatches(previous, path: write.path, session: session)
                recovered = verified && recovered
            }
            if recovered {
                return (false, recoveryNeeded ? "The Island setting was not saved; the previous plists were restored." :
                    "The Island setting was not saved; the previous plist is intact.")
            }
            return (false, "The Island setting and its recovery could not be verified. Recheck before changing it again.")
        }
    }

    private func islandSnapshots(path: String, session: IslandSession) throws -> [IslandSnapshot] {
        try Self.islandPaths(for: path).map { candidate in
            switch session.document(candidate, EaglePropertyListService.maximumDocumentBytes) {
            case .missing:
                return IslandSnapshot(path: candidate, previous: nil, dictionary: [:], stored: nil)
            case .unreadable:
                throw IslandIssue(message: "Could not snapshot the Island preferences; nothing was changed.")
            case .present(let data):
                guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                      let dictionary = plist as? [String: Any] else {
                    throw IslandIssue(message: "Could not snapshot the Island preferences; nothing was changed.")
                }
                var stored: Bool?
                if let value = dictionary[Self.islandSuppressionKey] {
                    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                        throw IslandIssue(message: "The stored Island setting is not a Boolean; nothing was changed.")
                    }
                    stored = number.boolValue
                }
                return IslandSnapshot(path: candidate, previous: data, dictionary: dictionary, stored: stored)
            }
        }
    }

    private func islandDocumentMatches(_ expected: Data?, path: String, session: IslandSession) -> Bool {
        switch session.document(path, EaglePropertyListService.maximumDocumentBytes) {
        case .present(let data): return data == expected
        case .missing: return expected == nil
        case .unreadable: return false
        }
    }

    private static func normalizedIslandPath(_ path: String) -> String {
        path.hasPrefix("/var/") ? "/private" + path : path
    }

    private static func islandPaths(for path: String) -> [String] {
        let normalized = normalizedIslandPath(path)
        return islandPreferencePaths.contains(where: { normalizedIslandPath($0) == normalized }) ? islandPreferencePaths : [path]
    }

    /// A failed stat/fileExists cannot distinguish absence from denied access.
    /// Only an actual listing of the parent can establish this no-op case.
    private static func localIslandAbsence(path: String) -> IslandDocument {
        let url = URL(fileURLWithPath: path)
        guard let names = try? FileManager.default.contentsOfDirectory(
            atPath: url.deletingLastPathComponent().path
        ) else { return .unreadable }
        return names.contains(url.lastPathComponent) ? .unreadable : .missing
    }
}

/// Temporary composition bridge: the view receives only Eagle operations.
/// Replacing this bridge does not require changing its document/UI logic.
extension EagleMobileGestaltAccess {
    /// Capture only; file reads occur later in GlobalStyleReader.read().
    static func makeGlobalStyleReader(manager: EagleAccessManager) -> GlobalStyleReader {
        GlobalStyleReader(snapshot: manager.fileBrowserReadSnapshot(), sandboxReady: manager.sbxready)
    }

    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            overwrite: { path, data, fallback in
                manager.overwriteFile(target: path, data: data, fallback_vfs: fallback)
            },
            read: { path, maximumSize in
                guard maximumSize > 0,
                      let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                      let size = (attributes[.size] as? NSNumber)?.int64Value,
                      size > 0, size <= Int64(maximumSize),
                      let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      data.count == Int(size) else { return nil }
                return data
            },
            respring: { manager.respring() },
            islandSession: { makeIslandSession(manager: manager) }
        )
    }

    private static func makeIslandSession(manager: EagleAccessManager) -> IslandSession {
        let snapshot = manager.fileBrowserReadSnapshot()
        let writer = snapshot.engine as? any EagleVFSWriteAccess
        let sandboxReady = manager.sbxready
        return IslandSession(
            document: { path, maximumSize in
                readIslandDocument(path: path, maximumSize: maximumSize, snapshot: snapshot)
            },
            overwrite: { path, data in
                // Keep the same safe sandbox writer, but never let its
                // fallback select a new engine during this transaction.
                let local = manager.overwriteFile(target: path, data: data, fallback_vfs: false)
                if local.ok || EagleSandboxFileWriter.isUnsafeTargetFailure(local) { return local }
                guard snapshot.isVFSReady, let writer,
                      !EagleSandboxFileWriter.knownUnsafeTarget(path: path) else { return local }
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("eagle-island-preference-" + UUID().uuidString + ".plist")
                defer { try? FileManager.default.removeItem(at: temporary) }
                do { try data.write(to: temporary, options: .atomic) }
                catch { return (false, "Could not stage the Island preferences: \(error.localizedDescription)") }
                let result = writer.overwriteFile(target: path, source: temporary.path)
                return result == 0 ? (true, "Island preferences overwritten.") :
                    (false, "Island preference overwrite failed (\(result)).")
            },
            begin: {
                guard sandboxReady, manager.sbxready, let reservation = snapshot.nativeReservation else { return false }
                return reservation.begin(reservation.generation)
            },
            end: { snapshot.nativeReservation?.end() }
        )
    }

    /// Shared ordinary file reader. A caller owns the captured reservation;
    /// this helper never chooses a provider, writes or nests a reservation.
    private nonisolated static func readIslandDocument(
        path: String, maximumSize: Int, snapshot: EagleFileBrowserReadSnapshot
    ) -> IslandDocument {
        guard maximumSize > 0 else { return .unreadable }
        var observedExisting = false
        if let attributes = try? FileManager.default.attributesOfItem(atPath: path) {
            observedExisting = true
            if let size = (attributes[.size] as? NSNumber)?.int64Value,
               size > 0, size <= Int64(maximumSize),
               let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               data.count == Int(size) {
                return .present(data)
            }
        }
        // The outer session already holds the captured generation.
        // Do not nest snapshot.readFile/listDirectory reservations.
        if snapshot.isVFSReady {
            let size = snapshot.engine.fileSize(path: path)
            if size >= 0 { observedExisting = true }
            if size > 0, size <= Int64(maximumSize),
               let data = snapshot.engine.readFile(path: path, maxSize: maximumSize),
               data.count == Int(size), snapshot.engine.fileSize(path: path) == size {
                return .present(data)
            }
        }
        // A readable parent in another access route cannot override
        // positive evidence that this target exists but is unreadable.
        if observedExisting { return .unreadable }
        let url = URL(fileURLWithPath: path)
        var confirmedMissing = false
        if let names = try? FileManager.default.contentsOfDirectory(
            atPath: url.deletingLastPathComponent().path
        ) {
            if names.contains(url.lastPathComponent) { return .unreadable }
            confirmedMissing = true
        }
        if snapshot.isVFSReady,
           case .listed(let entries) = snapshot.engine.listDirectory(
            path: url.deletingLastPathComponent().path
           ) {
            if entries.contains(where: { $0.name == url.lastPathComponent }) { return .unreadable }
            confirmedMissing = true
        }
        return confirmedMissing ? .missing : .unreadable
    }
}
