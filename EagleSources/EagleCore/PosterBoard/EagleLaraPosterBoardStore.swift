import CryptoKit
import Darwin
import Foundation

/// Captured on the UI actor; a worker can use only this exact native generation.
nonisolated struct EagleLaraPosterBoardSession: Sendable {
    let generation: UInt64
    let begin: @Sendable (UInt64) -> Bool
    let end: @Sendable () -> Void
    let isReady: @Sendable () -> Bool
}

/// Direct, prepared-sandbox publication. Objects are never recursively deleted:
/// selective Restore parks the verified owned inode in Eagle's private recovery
/// directory. Durable intents precede every move out of or into PosterBoard.
nonisolated final class EagleLaraPosterBoardStore: @unchecked Sendable {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    enum Checkpoint: Sendable {
        case beforePublish, afterPublish, beforeQuarantine, afterQuarantine
    }
    struct Identity: Codable, Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
        let kind: UInt16
        init(_ info: stat) {
            device = UInt64(UInt32(bitPattern: info.st_dev))
            inode = UInt64(info.st_ino)
            kind = UInt16(info.st_mode & mode_t(S_IFMT))
        }
    }
    struct Entry: Codable, Equatable, Sendable {
        let path: String
        let directory: Bool
        let bytes: UInt64
        let hash: String
    }
    struct Fingerprint: Codable, Equatable, Sendable { let entries: [Entry] }
    enum Kind: String, Codable { case descriptor, probe }
    enum Phase: String, Codable { case publishIntent, installed, quarantineIntent, quarantined, recoveryRequired }
    struct Receipt: Codable {
        let version: Int
        let id: String
        let created: TimeInterval
        let machine: String
        let build: String
        let generation: UInt64
        let kind: Kind
        let provider: String
        let container: String
        let storeName: String?
        let targetName: String
        let targetParent: Identity
        let owned: Identity
        let fingerprints: [Fingerprint]
        var phase: Phase
        var detail: String
    }
    private struct Latest: Codable {
        let version: Int
        let machine: String
        let build: String
        let id: String
        let container: String
        let storeName: String?
        let provider: String
        let targetName: String
    }
    private struct Target {
        let fd: Int32
        let url: URL
        let provider: String
        let container: String
        let storeName: String
        let identity: Identity
    }

    private static let operationLock = NSLock()
    static let providers = [
        "com.apple.WallpaperKit.CollectionsPoster",
        "com.apple.MercuryPoster",
        "com.apple.PhotosUIPrivate.PhotosPosterProvider"
    ]
    private let root: URL
    private let containers: URL
    private let machine: String
    private let build: String
    private let session: EagleLaraPosterBoardSession?
    private let checkpoint: @Sendable (Checkpoint, URL, URL) throws -> Void
    private let diagnostic: @Sendable (String) -> Void

    init(root: URL, containers: URL, machine: String, build: String,
         session: EagleLaraPosterBoardSession?,
         checkpoint: @escaping @Sendable (Checkpoint, URL, URL) throws -> Void = { _, _, _ in },
         diagnostic: @escaping @Sendable (String) -> Void = { _ in }) {
        self.root = Self.normalized(root)
        self.containers = Self.normalized(containers)
        self.machine = machine
        self.build = build
        self.session = session
        self.checkpoint = checkpoint
        self.diagnostic = diagnostic
    }

    var hasCapturedSession: Bool { session != nil }

    var latestInstalledDestination: URL? {
        // This small index is presentation only. Restore still loads the full
        // durable receipt and revalidates ownership on its worker.
        guard let parent = try? directory(root, create: false) else { return nil }
        defer { close(parent) }
        let fd = openat(parent, "latest.json", O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let data = try? readFile(fd, maximum: 16 * 1024),
              let latest = try? JSONDecoder().decode(Latest.self, from: data),
              (latest.version == 1 || latest.version == 2), latest.machine == machine, latest.build == build,
              UUID(uuidString: latest.id) != nil, UUID(uuidString: latest.container) != nil,
              UUID(uuidString: latest.targetName) != nil, Self.providers.contains(latest.provider) else { return nil }
        guard let storeName = Self.recordedStore(version: latest.version, name: latest.storeName) else { return nil }
        return destination(container: latest.container, storeName: storeName,
                           provider: latest.provider, name: latest.targetName, directory: true)
    }

    var recoveryDetail: String {
        guard let records = try? receipts() else { return "local receipt unavailable or invalid" }
        let pending = records.filter { $0.phase == .publishIntent || $0.phase == .quarantineIntent || $0.phase == .recoveryRequired }
        return "ownedReceipts=\(records.count) recoveryPending=\(pending.count); no PosterBoard access tested"
    }

    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        try transaction {
            try recoverProbes()
            var verified: [String] = []
            for provider in Self.providers {
                let target: Target
                do { target = try resolve(provider: provider) }
                catch {
                    let detail = String(error.localizedDescription.prefix(768)).replacingOccurrences(of: "\n", with: " ")
                    diagnostic("(posterboard discovery) provider=\(provider) result=unavailable error=\(detail)")
                    continue
                }
                defer { close(target.fd) }
                try probe(target)
                verified.append("\(provider) [store=\(target.storeName)]")
            }
            guard !verified.isEmpty else {
                throw fail("PosterBoard's existing descriptor folders could not be verified. No wallpaper was changed.")
            }
            try updateLatestIndex()
            return EaglePosterBoardAccessResult(canRead: true, canWrite: true, writeProbeVerified: true,
                detail: "Prepared lara access: owned scratch write/read/move verified in \(verified.joined(separator: ", ")). Visible wallpaper effect is unverified.")
        }
    }

    func install(descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        try transaction {
            try recoverProbes()
            let target = try resolve(provider: provider)
            defer { close(target.fd) }
            try probe(target)
            let expected = try fingerprint(descriptor, kind: .descriptor)
            let id = UUID().uuidString.uppercased()
            let work = try workDirectory(id)
            let staged = work.appendingPathComponent("payload", isDirectory: true)
            // The source is Eagle's validated package. Verify both before and
            // after copying; nothing in PosterBoard is touched by a failed copy.
            try FileManager.default.copyItem(at: descriptor, to: staged)
            guard try fingerprint(staged, kind: .descriptor) == expected,
                  try fingerprint(descriptor, kind: .descriptor) == expected else {
                throw fail("Wallpaper staging changed during the copy; staged data was retained for recovery.")
            }
            try synchronizeTree(staged)
            let owned = try identity(staged)
            let name = UUID().uuidString.uppercased()
            var receipt = Receipt(version: 2, id: id, created: Date().timeIntervalSince1970,
                machine: machine, build: build, generation: session!.generation, kind: .descriptor,
                provider: provider, container: target.container, storeName: target.storeName, targetName: name,
                targetParent: target.identity, owned: owned, fingerprints: [expected],
                phase: .publishIntent, detail: "owned staged copy; publication not yet confirmed")
            try save(receipt, first: true)
            let destination = target.url.appendingPathComponent(name, isDirectory: true)
            try checkpoint(.beforePublish, destination, quarantine(receipt))
            try verifyParent(target)
            try move(staged, toFD: target.fd, name: name)
            try checkpoint(.afterPublish, destination, quarantine(receipt))
            try verifyParent(target)
            try verifyOwned(destination, receipt)
            receipt.phase = .installed
            receipt.detail = "owned descriptor copied and read back; visible effect unverified"
            try save(receipt)
            return PosterBoardInstallResult(destination: destination, wasCreated: true)
        }
    }

    func restore(at destination: URL) throws {
        try transaction {
            let path = Self.normalized(destination).path
            guard var receipt = try receipts().first(where: { self.destination($0).path == path && $0.kind == .descriptor }) else {
                throw fail("Only a wallpaper with an Eagle lara ownership receipt can be restored.")
            }
            let target = try recordedTarget(receipt)
            defer { close(target.fd) }
            guard target.identity == receipt.targetParent else { throw fail("PosterBoard's descriptor directory changed. Recovery was preserved.") }
            // A fresh scratch proves effective sandbox access, not only flags.
            try probe(target)
            try park(&receipt, target: target)
        }
    }

    private func transaction<T>(_ operation: () throws -> T) throws -> T {
        guard Self.operationLock.try() else { throw fail("A wallpaper operation is already running.") }
        defer { Self.operationLock.unlock() }
        guard let session, session.begin(session.generation) else {
            throw fail("The captured lara session expired or native access is busy. Prepare Eagle again.")
        }
        defer { session.end() }
        guard session.isReady() else { throw fail("Lara's applied profile or VFS is no longer verified. Prepare Eagle again.") }
        return try operation()
    }

    private func probe(_ target: Target) throws {
        let id = UUID().uuidString.uppercased()
        let work = try workDirectory(id)
        let staged = work.appendingPathComponent("payload")
        let first = Data(("EAGLE-LARA-PROBE-" + id + "-0").utf8)
        let second = Data(("EAGLE-LARA-PROBE-" + id + "-1").utf8)
        try exclusiveWrite(first, to: staged)
        let owned = try identity(staged)
        let a = try fingerprint(staged, kind: .probe)
        let b = Fingerprint(entries: [Entry(path: "payload", directory: false,
                                           bytes: UInt64(second.count), hash: Self.hash(second))])
        var receipt = Receipt(version: 2, id: id, created: Date().timeIntervalSince1970,
            machine: machine, build: build, generation: session!.generation, kind: .probe,
            provider: target.provider, container: target.container, storeName: target.storeName, targetName: ".eagle-lara-probe-" + id,
            targetParent: target.identity, owned: owned, fingerprints: [a, b],
            phase: .publishIntent, detail: "owned scratch publication intent")
        try save(receipt, first: true)
        let destination = self.destination(receipt)
        try verifyParent(target)
        try move(staged, toFD: target.fd, name: receipt.targetName)
        let fd = openat(target.fd, receipt.targetName, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw fail("PosterBoard scratch cannot be opened for write. Recovery was retained.") }
        defer { close(fd) }
        var status = stat()
        guard fstat(fd, &status) == 0, Identity(status) == owned else {
            throw fail("Scratch identity changed. Recovery was retained.")
        }
        let sent = second.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        guard sent == second.count, fsync(fd) == 0 else { throw fail("Scratch write failed. Recovery was retained.") }
        try verifyOwned(destination, receipt)
        try verifyParent(target)
        try park(&receipt, target: target)
    }

    /// Crash recovery and normal Restore share the same ownership checks. No
    /// recursive removal occurs, even after a verified move into quarantine.
    private func park(_ receipt: inout Receipt, target: Target) throws {
        let original = destination(receipt)
        let parked = quarantine(receipt)
        let staged = workURL(receipt.id).appendingPathComponent("payload")
        if exists(parked) {
            do {
                try verifyOwned(parked, receipt)
                receipt.phase = .quarantined
                receipt.detail = "owned object retained in Eagle quarantine; PosterBoard visibility unverified"
                try save(receipt)
                return
            } catch {
                try returnForeignObject(parked, original: original, target: target, receipt: &receipt)
                throw fail("A different object was moved. Eagle did not delete it; recovery must be checked.")
            }
        }
        // A failed exclusive publication may have left the owned copy in
        // staging while an unrelated item occupies the requested destination.
        if exists(staged) {
            try verifyOwned(staged, receipt)
            receipt.phase = .quarantined
            receipt.detail = "owned copy retained in Eagle staging; no PosterBoard object was removed by this Restore"
            try save(receipt)
            return
        }
        guard receipt.phase != .quarantined else {
            throw fail("The recorded quarantine object is unavailable. Recovery cannot be verified.")
        }
        try verifyParent(target)
        try verifyOwned(original, receipt)
        receipt.phase = .quarantineIntent
        receipt.detail = "quarantine intent persisted before moving the owned object"
        try save(receipt)
        try checkpoint(.beforeQuarantine, original, parked)
        let parent = try directory(workURL(receipt.id), create: false)
        defer { close(parent) }
        guard renameatx_np(target.fd, receipt.targetName, parent, "quarantine", UInt32(RENAME_EXCL)) == 0 else {
            throw fail("Wallpaper quarantine move failed; receipt and data were preserved.")
        }
        try sync(target.fd); try sync(parent)
        try checkpoint(.afterQuarantine, original, parked)
        do {
            try verifyOwned(parked, receipt)
        } catch {
            try returnForeignObject(parked, original: original, target: target, receipt: &receipt)
            throw fail("Wallpaper identity changed during Restore. The moved object was preserved, not deleted.")
        }
        receipt.phase = .quarantined
        receipt.detail = "owned object moved and verified in Eagle quarantine; no recursive deletion"
        try save(receipt)
    }

    private func returnForeignObject(_ parked: URL, original: URL, target: Target, receipt: inout Receipt) throws {
        let before = try identity(parked)
        let parent = try directory(workURL(receipt.id), create: false)
        defer { close(parent) }
        let returned = renameatx_np(parent, "quarantine", target.fd, receipt.targetName, UInt32(RENAME_EXCL)) == 0
        if returned { try sync(parent); try sync(target.fd) }
        let verified = returned && (try? identity(original)) == before
        receipt.phase = .recoveryRequired
        receipt.detail = verified
            ? "foreign object returned without replacement; owned wallpaper recovery is uncertain"
            : "foreign object retained in quarantine; destination occupied or restoration unverified"
        try save(receipt)
    }

    private func recoverProbes() throws {
        for var receipt in try receipts() where receipt.kind == .probe && receipt.phase != .quarantined {
            let target = try recordedTarget(receipt)
            defer { close(target.fd) }
            guard target.identity == receipt.targetParent else { throw fail("A scratch recovery directory changed; no wallpaper was installed.") }
            try park(&receipt, target: target)
        }
    }

    private func resolve(provider: String, container wanted: String? = nil,
                         storeName wantedStore: String? = nil) throws -> Target {
        guard Self.providers.contains(provider) else { throw fail("Unsupported wallpaper provider.") }
        guard wanted == nil || UUID(uuidString: wanted!) != nil,
              wantedStore == nil || Self.validStoreName(wantedStore!) else {
            throw fail("Invalid recorded PosterBoard directory.")
        }
        var uuidDirectories = 0, readableMetadata = 0, matchingContainers = 0
        var storeDirectories = 0, targetCount = 0, metadataFailures = 0
        var attributeChecks = 0, attributeMatches = 0, attributeFailures = 0
        var stage = "containers-root", failureErrno: Int32 = 0, outcome = "failed"
        var targetFailure: (stage: String, code: Int32)?
        var selected: Target?
        var transferred = false
        defer {
            if !transferred, let selected { close(selected.fd) }
            diagnostic("(posterboard discovery) provider=\(provider) result=\(outcome) " +
                "uuidDirs=\(uuidDirectories) metadataReadable=\(readableMetadata) " +
                "metadataFailures=\(metadataFailures) matchingContainers=\(matchingContainers) " +
                "attributeChecks=\(attributeChecks) attributeMatches=\(attributeMatches) attributeFailures=\(attributeFailures) " +
                "storeDirs=\(storeDirectories) targets=\(targetCount) stage=\(stage) errno=\(failureErrno) " +
                "recordedRoute=\(wanted != nil && wantedStore != nil)")
        }
        let fd: Int32
        do { fd = try directory(containers, create: false) }
        catch {
            failureErrno = errno
            throw fail("PosterBoard container root cannot be read. \(error.localizedDescription)")
        }
        defer { close(fd) }
        stage = "containers-list"
        let names = try wanted.map { [$0] } ?? directoryNames(fd, limit: 4096)
        for name in names where UUID(uuidString: name) != nil {
            uuidDirectories += 1
            stage = "container-open"
            let candidate = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard candidate >= 0 else { failureErrno = errno; continue }
            defer { close(candidate) }
            stage = "container-metadata"
            let metadata = openat(candidate, ".com.apple.mobile_container_manager.metadata.plist", O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            let matches: Bool
            if metadata >= 0 {
                do {
                    defer { close(metadata) }
                    matches = try autoreleasepool {
                        let bytes = try readFile(metadata, maximum: 1024 * 1024)
                        readableMetadata += 1
                        guard let values = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any] else { return false }
                        return values["MCMMetadataIdentifier"] as? String == "com.apple.PosterBoard"
                    }
                } catch { failureErrno = errno; metadataFailures += 1; continue }
            } else {
                let openError = errno
                failureErrno = openError; metadataFailures += 1
                // Some containers expose their MCM owner on the directory even
                // when the metadata file is unavailable. Keep the same opened,
                // no-follow directory; a filename or layout alone is not proof.
                guard openError == EPERM || openError == EACCES || openError == ENOENT else { continue }
                stage = "container-attributes"; attributeChecks += 1
                do { matches = try matchesPosterBoardOwnerAttributes(candidate) }
                catch { attributeFailures += 1; continue }
                if matches { attributeMatches += 1 }
            }
            guard matches else { continue }
            matchingContainers += 1
            stage = "store-root"
            let storeRoot: Int32
            do {
                storeRoot = try relativeDirectory(candidate,
                    components: ["Library", "Application Support", "PRBPosterExtensionDataStore"])
            } catch { failureErrno = errno; targetFailure = (stage, errno); continue }
            defer { close(storeRoot) }
            stage = "store-list"
            let stores = try wantedStore.map { [$0] } ?? directoryNames(storeRoot, limit: 32)
            for storeName in stores where Self.validStoreName(storeName) {
                stage = "store-open"
                let store = openat(storeRoot, storeName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard store >= 0 else { failureErrno = errno; targetFailure = (stage, errno); continue }
                defer { close(store) }
                storeDirectories += 1
                stage = "provider-descriptors"
                let targetFD: Int32
                do { targetFD = try relativeDirectory(store, components: ["Extensions", provider, "descriptors"]) }
                catch { failureErrno = errno; targetFailure = (stage, errno); continue }
                var status = stat()
                guard fstat(targetFD, &status) == 0 else {
                    failureErrno = errno; close(targetFD)
                    throw fail("PosterBoard directory identity could not be read.")
                }
                targetCount += 1
                guard selected == nil else {
                    close(targetFD); outcome = "ambiguous"; stage = "target-identity"; failureErrno = 0
                    throw fail("More than one existing PosterBoard descriptor directory matches \(provider). No directory was selected.")
                }
                let url = descriptorDirectory(container: name, storeName: storeName, provider: provider)
                selected = Target(fd: targetFD, url: url, provider: provider, container: name,
                                  storeName: storeName, identity: Identity(status))
            }
        }
        guard let selected else {
            outcome = "missing"
            if let targetFailure { stage = targetFailure.stage; failureErrno = targetFailure.code }
            throw fail("No verified existing descriptor directory for \(provider) " +
                "(containers=\(matchingContainers), readableMetadata=\(readableMetadata), " +
                "stores=\(storeDirectories), stage=\(stage), errno=\(failureErrno)).")
        }
        stage = "selected"; outcome = "verified-existing"; failureErrno = 0
        transferred = true
        diagnostic("(posterboard discovery) provider=\(provider) selectedStore=\(String(reflecting: selected.storeName)) existingOnly=true")
        return selected
    }

    /// MCM directory attributes are an alternative owner record, not a path
    /// hint. Every present attribute must independently name PosterBoard.
    /// Readable metadata remains authoritative and never enters this fallback.
    private func matchesPosterBoardOwnerAttributes(_ fd: Int32) throws -> Bool {
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw fail("Container attribute identity is unavailable.")
        }
        let names = ["com.apple.containermanager.identifier", "com.apple.containermanager.identity"]
        var evidence: [Bool] = []
        for name in names {
            let length = fgetxattr(fd, name, nil, 0, 0, 0)
            if length < 0 && errno == ENOATTR { continue }
            guard length > 0, length <= 64 * 1024 else {
                throw fail("Container owner attribute is unavailable or too large.")
            }
            var bytes = Data(count: length)
            let received = bytes.withUnsafeMutableBytes { fgetxattr(fd, name, $0.baseAddress, $0.count, 0, 0) }
            guard received == length, fgetxattr(fd, name, nil, 0, 0, 0) == length else {
                throw fail("Container owner attribute changed while reading.")
            }
            var repeated = Data(count: length)
            let reread = repeated.withUnsafeMutableBytes { fgetxattr(fd, name, $0.baseAddress, $0.count, 0, 0) }
            guard reread == length, repeated == bytes else {
                throw fail("Container owner attribute changed while reading.")
            }
            if name == names[0] {
                // Accept an exact textual owner, optionally C-string terminated.
                let owner = Data("com.apple.PosterBoard".utf8)
                evidence.append(bytes == owner || bytes == owner + Data([0]))
            } else {
                evidence.append(Self.isPosterBoardIdentityAttribute(bytes))
            }
        }
        var after = stat()
        guard fstat(fd, &after) == 0, Identity(after) == Identity(before),
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw fail("Container changed while reading its owner attributes.")
        }
        return !evidence.isEmpty && evidence.allSatisfy { $0 }
    }

    private static func isPosterBoardIdentityAttribute(_ bytes: Data) -> Bool {
        if let plist = try? PropertyListSerialization.propertyList(from: bytes, format: nil) {
            guard let values = plist as? [String: Any] else { return false }
            return values["MCMMetadataIdentifier"] as? String == "com.apple.PosterBoard"
        }
        guard let text = String(data: bytes, encoding: .utf8), !text.contains("\0") else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("<"), !trimmed.hasPrefix("bplist"),
              text.unicodeScalars.allSatisfy({ scalar in
                  scalar.value == 9 || scalar.value == 10 || scalar.value == 13 ||
                      !CharacterSet.controlCharacters.contains(scalar)
              }) else { return false }
        let identifiers = text.components(separatedBy: "\n").compactMap { raw -> String? in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("identifier:") else { return nil }
            return String(line.dropFirst("identifier:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // No reverse-DNS substring guessing, preference-file hints or ambiguous
        // multi-owner blobs are allowed to select a native container.
        return !identifiers.isEmpty && identifiers.allSatisfy { $0 == "com.apple.PosterBoard" }
    }

    private func recordedTarget(_ receipt: Receipt) throws -> Target {
        guard let storeName = Self.recordedStore(version: receipt.version, name: receipt.storeName) else {
            throw fail("Invalid recorded PosterBoard directory; recovery was retained.")
        }
        return try resolve(provider: receipt.provider, container: receipt.container, storeName: storeName)
    }

    /// Enumerates only entries of an already-open directory. No recursive or
    /// speculative search; the caller applies the exact container/layout roles.
    private func directoryNames(_ fd: Int32, limit: Int) throws -> [String] {
        let duplicate = dup(fd)
        guard duplicate >= 0 else { throw fail("PosterBoard directory cannot be duplicated.") }
        guard fcntl(duplicate, F_SETFD, FD_CLOEXEC) == 0, let stream = fdopendir(duplicate) else {
            close(duplicate); throw fail("PosterBoard directory cannot be listed.")
        }
        defer { closedir(stream) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.pointee.d_name)) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            guard names.count < limit else { throw fail("PosterBoard directory listing exceeds its \(limit)-entry limit.") }
            names.append(name)
            errno = 0
        }
        guard errno == 0 else { throw fail("PosterBoard directory listing failed (errno \(errno)).") }
        return names.sorted()
    }

    /// Open the observed route relative to its verified metadata container.
    /// Never creates native directories or follows a link in any component.
    private func relativeDirectory(_ parent: Int32, components: [String]) throws -> Int32 {
        var current = dup(parent)
        guard current >= 0 else { throw fail("PosterBoard parent directory is unavailable.") }
        do {
            guard fcntl(current, F_SETFD, FD_CLOEXEC) == 0 else { throw fail("PosterBoard parent descriptor cannot be protected.") }
            for component in components {
                guard !component.isEmpty, component != ".", component != "..",
                      !component.contains("/"), !component.utf8.contains(0) else { throw fail("Unsafe PosterBoard directory component.") }
                let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw fail("PosterBoard directory component \(component) is unavailable (errno \(errno)).") }
                close(current); current = next
            }
            return current
        } catch { close(current); throw error }
    }

    private static func validStoreName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 && !name.hasPrefix(".") &&
            !name.contains("/") && !name.contains("\\") &&
            !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Old receipts are permanently bound to the original61 route. A newly
    /// discovered route is recorded before publication and never guessed later.
    private static func recordedStore(version: Int, name: String?) -> String? {
        if version == 1 { return name == nil ? "61" : nil }
        guard version == 2, let name, validStoreName(name) else { return nil }
        return name
    }

    private func verifyParent(_ target: Target) throws {
        // Revalidate both the MCM owner and the exact recorded route before
        // publication and after readback; never rediscover a replacement.
        let checked = try resolve(provider: target.provider, container: target.container, storeName: target.storeName)
        defer { close(checked.fd) }
        guard checked.identity == target.identity else {
            throw fail("PosterBoard's target directory changed; recovery was retained.")
        }
    }
    private func verifyOwned(_ url: URL, _ receipt: Receipt) throws {
        let parent = try directory(url.deletingLastPathComponent(), create: false)
        defer { close(parent) }
        let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (receipt.kind == .descriptor ? O_DIRECTORY : 0)
        let fd = openat(parent, url.lastPathComponent, flags)
        guard fd >= 0 else { throw fail("Owned wallpaper object cannot be opened safely.") }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, Identity(before) == receipt.owned,
              receipt.fingerprints.contains(try fingerprint(fd, kind: receipt.kind)) else {
            throw fail("Wallpaper ownership or fingerprint did not match. No object was deleted.")
        }
        // Bind both identity and bytes to the same open object, then ensure
        // the directory entry still names that object after the readback.
        var after = stat()
        guard fstatat(parent, url.lastPathComponent, &after, AT_SYMLINK_NOFOLLOW) == 0,
              Identity(after) == Identity(before) else {
            throw fail("Wallpaper object was replaced during verification. Recovery was retained.")
        }
    }

    private func fingerprint(_ url: URL, kind: Kind) throws -> Fingerprint {
        let parent = try directory(url.deletingLastPathComponent(), create: false)
        defer { close(parent) }
        let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (kind == .descriptor ? O_DIRECTORY : 0)
        let fd = openat(parent, url.lastPathComponent, flags)
        guard fd >= 0 else { throw fail("Wallpaper fingerprint source is unavailable or unsafe.") }
        defer { close(fd) }
        return try fingerprint(fd, kind: kind)
    }

    private func fingerprint(_ fd: Int32, kind: Kind) throws -> Fingerprint {
        if kind == .probe {
            let bytes = try readFile(fd, maximum: 1024)
            return Fingerprint(entries: [Entry(path: "payload", directory: false, bytes: UInt64(bytes.count), hash: Self.hash(bytes))])
        }
        var entries: [Entry] = []
        var total: UInt64 = 0
        try enumerate(fd, prefix: "", depth: 0, entries: &entries, total: &total)
        let files = entries.filter { !$0.directory }
        let required = ["com.apple.posterkit.provider.descriptor.identifier", "com.apple.posterkit.role.identifier", "providerInfo.plist"]
        guard required.allSatisfy({ name in files.contains { $0.path == name && $0.bytes > 0 } }),
              entries.contains(where: { $0.path == "versions" && $0.directory }),
              files.count >= 4, total > 64 else { throw fail("Wallpaper descriptor is incomplete.") }
        return Fingerprint(entries: entries.sorted { $0.path < $1.path })
    }

    private func enumerate(_ fd: Int32, prefix: String, depth: Int, entries: inout [Entry], total: inout UInt64) throws {
        guard depth <= 16 else { throw fail("Wallpaper directory is too deep.") }
        var directoryBefore = stat()
        guard fstat(fd, &directoryBefore) == 0 else { throw fail("Wallpaper directory identity is unavailable.") }
        let enumeratorFD = dup(fd)
        guard enumeratorFD >= 0 else { throw fail("Wallpaper directory cannot be duplicated safely.") }
        guard fcntl(enumeratorFD, F_SETFD, FD_CLOEXEC) == 0, let stream = fdopendir(enumeratorFD) else {
            close(enumeratorFD)
            throw fail("Wallpaper directory cannot be enumerated safely.")
        }
        defer { closedir(stream) }
        while let pointer = readdir(stream) {
            let entry = pointer.pointee
            let name = withUnsafePointer(to: entry.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.d_name)) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            guard !name.isEmpty, !name.contains("/"), entries.count < 8192 else { throw fail("Wallpaper inventory exceeds its limit.") }
            let relative = prefix.isEmpty ? name : prefix + "/" + name
            var status = stat()
            guard fstatat(fd, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else { throw fail("Wallpaper entry changed while reading.") }
            if status.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) {
                let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { throw fail("Wallpaper subdirectory is unsafe.") }
                defer { close(child) }
                entries.append(Entry(path: relative, directory: true, bytes: 0, hash: ""))
                try enumerate(child, prefix: relative, depth: depth + 1, entries: &entries, total: &total)
            } else {
                guard status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), status.st_nlink == 1, status.st_size >= 0 else {
                    throw fail("Wallpaper links and special files are not accepted.")
                }
                let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard file >= 0 else { throw fail("Wallpaper file is unavailable.") }
                defer { close(file) }
                var opened = stat()
                guard fstat(file, &opened) == 0, Identity(opened) == Identity(status) else { throw fail("Wallpaper file identity changed.") }
                let digest = try hashFile(file, maximum: 1_200 * 1024 * 1024)
                total += digest.bytes
                guard total <= 1_200 * 1024 * 1024 else { throw fail("Wallpaper expanded data exceeds its limit.") }
                entries.append(Entry(path: relative, directory: false, bytes: digest.bytes, hash: digest.hash))
            }
        }
        var directoryAfter = stat()
        guard fstat(fd, &directoryAfter) == 0, Identity(directoryAfter) == Identity(directoryBefore),
              directoryAfter.st_mtimespec.tv_sec == directoryBefore.st_mtimespec.tv_sec,
              directoryAfter.st_mtimespec.tv_nsec == directoryBefore.st_mtimespec.tv_nsec else {
            throw fail("Wallpaper directory changed during its inventory.")
        }
    }

    private func hashFile(_ fd: Int32, maximum: Int) throws -> (bytes: UInt64, hash: String) {
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_nlink == 1, before.st_size >= 0, before.st_size <= maximum else {
            throw fail("Wallpaper file metadata is invalid or too large.")
        }
        var count: UInt64 = 0
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let received = read(fd, &buffer, buffer.count)
            if received < 0 && errno == EINTR { continue }
            guard received >= 0 else { throw fail("Wallpaper file read failed.") }
            if received == 0 { break }
            count += UInt64(received)
            guard count <= UInt64(maximum) else { throw fail("Wallpaper file grew beyond its limit.") }
            hasher.update(data: Data(buffer.prefix(received)))
        }
        var after = stat()
        guard fstat(fd, &after) == 0, Identity(after) == Identity(before), after.st_size == before.st_size,
              after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec,
              count == UInt64(before.st_size) else { throw fail("Wallpaper file changed while hashing.") }
        return (count, hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private func synchronizeTree(_ url: URL, depth: Int = 0) throws {
        guard depth <= 16 else { throw fail("Wallpaper staging became too deep.") }
        let fd = try directory(url, create: false)
        defer { close(fd) }
        let enumeratorFD = dup(fd)
        guard enumeratorFD >= 0 else { throw fail("Staging directory cannot be duplicated safely.") }
        guard fcntl(enumeratorFD, F_SETFD, FD_CLOEXEC) == 0, let stream = fdopendir(enumeratorFD) else {
            close(enumeratorFD)
            throw fail("Staging cannot be synchronized.")
        }
        defer { closedir(stream) }
        while let pointer = readdir(stream) {
            let entry = pointer.pointee
            let name = withUnsafePointer(to: entry.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.d_name)) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw fail("Staging entry changed before synchronization.") }
            if info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) {
                try synchronizeTree(url.appendingPathComponent(name, isDirectory: true), depth: depth + 1)
            } else {
                guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1 else {
                    throw fail("Unsafe staging entry before synchronization.")
                }
                let child = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { throw fail("Staging file cannot be synchronized.") }
                defer { close(child) }
                try sync(child)
            }
        }
        try sync(fd)
    }

    private func readFile(_ fd: Int32, maximum: Int) throws -> Data {
        var status = stat()
        guard fstat(fd, &status) == 0, status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              status.st_nlink == 1, status.st_size >= 0, status.st_size <= maximum else { throw fail("File metadata is invalid or too large.") }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let received = read(fd, &buffer, buffer.count)
            if received < 0 && errno == EINTR { continue }
            guard received >= 0 else { throw fail("File read failed.") }
            if received == 0 { break }
            guard result.count <= maximum - received else { throw fail("File expanded beyond its size limit.") }
            result.append(contentsOf: buffer.prefix(received))
        }
        var after = stat()
        guard fstat(fd, &after) == 0, Identity(after) == Identity(status), after.st_size == status.st_size,
              after.st_mtimespec.tv_sec == status.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == status.st_mtimespec.tv_nsec,
              result.count == Int(status.st_size) else { throw fail("File changed while reading.") }
        return result
    }

    private func identity(_ url: URL) throws -> Identity {
        let parent = try directory(url.deletingLastPathComponent(), create: false)
        defer { close(parent) }
        var status = stat()
        guard fstatat(parent, url.lastPathComponent, &status, AT_SYMLINK_NOFOLLOW) == 0 else { throw fail("Owned wallpaper object is unavailable.") }
        return Identity(status)
    }

    private func directory(_ url: URL, create: Bool) throws -> Int32 {
        let normalized = Self.normalized(url)
        guard normalized.isFileURL, normalized.path.hasPrefix("/") else { throw fail("Wallpaper path is not absolute.") }
        var current = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard current >= 0 else { throw fail("Filesystem root is unavailable.") }
        do {
            for component in normalized.pathComponents.dropFirst() {
                guard component != ".", component != "..", !component.contains("/"), !component.utf8.contains(0) else { throw fail("Unsafe wallpaper path component.") }
                if create, mkdirat(current, component, 0o700) != 0, errno != EEXIST { throw fail("Eagle recovery directory cannot be created.") }
                let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw fail("Wallpaper path contains an inaccessible directory or link at \(component) (errno \(errno)).") }
                close(current); current = next
            }
            return current
        } catch { close(current); throw error }
    }

    private func exclusiveWrite(_ data: Data, to url: URL) throws {
        let parent = try directory(url.deletingLastPathComponent(), create: true)
        defer { close(parent) }
        let fd = openat(parent, url.lastPathComponent, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw fail("Eagle's owned staging destination is occupied.") }
        defer { close(fd) }
        var written = 0
        try data.withUnsafeBytes { raw in
            while written < raw.count {
                let count = write(fd, raw.baseAddress!.advanced(by: written), raw.count - written)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw fail("Eagle staging write failed.") }
                written += count
            }
        }
        try sync(fd); try sync(parent)
    }

    private func move(_ source: URL, toFD target: Int32, name: String) throws {
        let parent = try directory(source.deletingLastPathComponent(), create: false)
        defer { close(parent) }
        guard renameatx_np(parent, source.lastPathComponent, target, name, UInt32(RENAME_EXCL)) == 0 else {
            throw fail("The wallpaper destination is occupied or the direct move is unavailable. Nothing was replaced.")
        }
        try sync(parent); try sync(target)
    }

    private func receipts() throws -> [Receipt] {
        let folder = root.appendingPathComponent("receipts", isDirectory: true)
        guard exists(folder) else { return [] }
        let fd = try directory(folder, create: false)
        defer { close(fd) }
        var records: [Receipt] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            guard name.hasSuffix(".json"), UUID(uuidString: String(name.dropLast(5))) != nil else { continue }
            let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard file >= 0 else { throw fail("An ownership receipt cannot be read safely.") }
            let data: Data
            do { data = try readFile(file, maximum: 4 * 1024 * 1024) } catch { close(file); throw error }
            close(file)
            let receipt = try JSONDecoder().decode(Receipt.self, from: data)
            guard valid(receipt), receipt.id + ".json" == name else { throw fail("An ownership receipt is invalid; recovery was preserved.") }
            if receipt.machine == machine && receipt.build == build { records.append(receipt) }
        }
        return records
    }

    private func save(_ receipt: Receipt, first: Bool = false) throws {
        guard valid(receipt) else { throw fail("Refusing an invalid ownership receipt.") }
        let folder = root.appendingPathComponent("receipts", isDirectory: true)
        let parent = try directory(folder, create: true)
        defer { close(parent) }
        let name = receipt.id + ".json"
        if first {
            var info = stat()
            guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { throw fail("Ownership receipt already exists.") }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(receipt)
        let temp = ".receipt-" + UUID().uuidString
        try exclusiveWrite(data, to: folder.appendingPathComponent(temp))
        guard renameatx_np(parent, temp, parent, name, first ? UInt32(RENAME_EXCL) : 0) == 0 else { throw fail("Ownership receipt publication failed.") }
        try sync(parent)
        if receipt.kind == .descriptor { try updateLatestIndex() }
    }

    private func updateLatestIndex() throws {
        let pending = try receipts().filter { $0.kind == .descriptor && $0.phase != .quarantined }
        let latest = pending.max { $0.created < $1.created }
        let parent = try directory(root, create: true)
        defer { close(parent) }
        // A no-active marker avoids unlink races in the app-owned index too.
        let marker = Latest(version: 2, machine: machine, build: build,
            id: latest?.id ?? "", container: latest?.container ?? "",
            storeName: latest.flatMap { Self.recordedStore(version: $0.version, name: $0.storeName) },
            provider: latest?.provider ?? "", targetName: latest?.targetName ?? "")
        let data = try JSONEncoder().encode(marker)
        let temp = ".latest-" + UUID().uuidString
        try exclusiveWrite(data, to: root.appendingPathComponent(temp))
        guard renameatx_np(parent, temp, parent, "latest.json", 0) == 0 else { throw fail("Wallpaper receipt index could not be published.") }
        try sync(parent)
    }

    private func valid(_ r: Receipt) -> Bool {
        guard Self.recordedStore(version: r.version, name: r.storeName) != nil,
              UUID(uuidString: r.id) != nil, UUID(uuidString: r.container) != nil,
              Self.providers.contains(r.provider), !r.machine.isEmpty, !r.build.isEmpty,
              r.targetParent.kind == UInt16(S_IFDIR), r.targetParent.inode > 0, r.owned.inode > 0,
              r.created.isFinite, r.created > 0,
              !r.fingerprints.isEmpty, r.fingerprints.count <= 2,
              r.fingerprints.allSatisfy({ fingerprint in
                  !fingerprint.entries.isEmpty && fingerprint.entries.count <= 8192 &&
                  Set(fingerprint.entries.map(\.path)).count == fingerprint.entries.count &&
                  fingerprint.entries.allSatisfy { entry in
                      let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
                      return !entry.path.isEmpty && entry.path.utf8.count <= 4096 &&
                          !entry.path.utf8.contains(0) && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." } &&
                          (entry.directory ? (entry.bytes == 0 && entry.hash.isEmpty) :
                            (entry.bytes <= 1_200 * 1024 * 1024 && entry.hash.utf8.count == 64 &&
                             entry.hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }))
                  }
              }) else { return false }
        if r.kind == .descriptor { return UUID(uuidString: r.targetName) != nil && r.owned.kind == UInt16(S_IFDIR) }
        return r.targetName == ".eagle-lara-probe-" + r.id && r.owned.kind == UInt16(S_IFREG)
    }

    private func workDirectory(_ id: String) throws -> URL {
        guard UUID(uuidString: id) != nil else { throw fail("Invalid recovery identity.") }
        let url = workURL(id)
        guard !exists(url) else { throw fail("Eagle recovery destination is occupied.") }
        let parent = try directory(url.deletingLastPathComponent(), create: true)
        defer { close(parent) }
        guard mkdirat(parent, id, 0o700) == 0 else { throw fail("Eagle recovery work directory cannot be created.") }
        try sync(parent)
        return url
    }
    private func workURL(_ id: String) -> URL { root.appendingPathComponent("work", isDirectory: true).appendingPathComponent(id, isDirectory: true) }
    private func quarantine(_ r: Receipt) -> URL { workURL(r.id).appendingPathComponent("quarantine") }
    private func destination(_ r: Receipt) -> URL {
        // Every caller receives a validated receipt, or the fresh target of
        // resolve. A v1 receipt always remains on61; it is never rediscovered.
        destination(container: r.container,
                    storeName: Self.recordedStore(version: r.version, name: r.storeName)!,
                    provider: r.provider, name: r.targetName, directory: r.kind == .descriptor)
    }
    private func descriptorDirectory(container: String, storeName: String, provider: String) -> URL {
        containers.appendingPathComponent(container, isDirectory: true)
            .appendingPathComponent("Library/Application Support/PRBPosterExtensionDataStore", isDirectory: true)
            .appendingPathComponent(storeName, isDirectory: true).appendingPathComponent("Extensions", isDirectory: true)
            .appendingPathComponent(provider, isDirectory: true).appendingPathComponent("descriptors", isDirectory: true)
    }
    private func destination(container: String, storeName: String, provider: String, name: String, directory: Bool) -> URL {
        descriptorDirectory(container: container, storeName: storeName, provider: provider)
            .appendingPathComponent(name, isDirectory: directory)
    }
    private func exists(_ url: URL) -> Bool { var info = stat(); return lstat(Self.normalized(url).path, &info) == 0 }
    private func sync(_ fd: Int32) throws { guard fsync(fd) == 0 else { throw fail("Wallpaper state could not be synchronized. Recovery was retained.") } }
    private func fail(_ message: String) -> Failure { Failure(message: message) }
    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func normalized(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        return URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: url.hasDirectoryPath)
    }
}
