import CryptoKit
import Darwin
import Foundation

/// Transfers ordinary application data between identities. Runtime access,
/// kernel state and permissions are never made portable by this service.
nonisolated final class EagleIdentityMigrationService: @unchecked Sendable {
    static let legacyIdentifier = "com.leonardobaptiste.laracustom"
    static let newIdentifier = "app.eagle.personalization"
    private static let lock = NSRecursiveLock()
    private static let roots = ["Documents", "Library/Application Support", "Library/Caches"]
    private static let maximumBytes: Int64 = 3 * 1_024 * 1_024 * 1_024
    private static let maximumFiles = 30_000

    struct Summary: Sendable {
        let fileCount: Int
        let byteCount: Int64
    }

    enum Failure: LocalizedError {
        case unavailable, changedDuringExport, invalidData, needsRecovery, alreadyStarted, insufficientSpace
        var errorDescription: String? {
            switch self {
            case .unavailable: "Eagle could not safely access the migration files. The existing data was kept."
            case .changedDuringExport: "Data changed during export. Close other Eagle operations and try again."
            case .invalidData: "The migration file or its recovery information is invalid. Existing data was kept."
            case .needsRecovery: "An interrupted import requires recovery. Keep both installations and their transfer files."
            case .alreadyStarted: "Import is available before starting the new installation. Existing data was kept."
            case .insufficientSpace: "There is not enough free space to verify the complete transfer. Existing data was kept."
            }
        }
    }

    private struct Identity: Codable, Equatable {
        let device: Int64
        let inode: UInt64
        init(_ info: stat) { device = Int64(info.st_dev); inode = UInt64(info.st_ino) }
    }
    private struct Fingerprint: Equatable {
        let identity: Identity
        let size: Int64
        let modifiedSeconds: Int64
        let modifiedNanos: Int64
        let changedSeconds: Int64
        let changedNanos: Int64
        let digest: String?
    }
    private struct RootReceipt: Codable {
        let path: String
        let previous: Identity?
        let incoming: Identity
    }
    private struct Journal: Codable {
        let version: Int
        let transaction: String
        var committed: Bool
        let roots: [RootReceipt]
        let hadPreferences: Bool
    }

    let home: URL
    let bundleIdentifier: String
    private let defaults: UserDefaults
    private let domainName: String
    private let checkpoint: @Sendable (String) throws -> Void
    private let fm = FileManager.default
    private let workspace: URL
    private let workspaceSelectionFailure: Failure?
    private var journalURL: URL { workspace.appendingPathComponent("ImportJournal.json") }
    private var stateURL: URL { workspace.appendingPathComponent("SetupComplete") }

    init(
        home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? EagleIdentityMigrationService.newIdentifier,
        defaults: UserDefaults = .standard,
        domainName: String? = nil,
        checkpoint: @escaping @Sendable (String) throws -> Void = { _ in }
    ) {
        let normalizedHome = home.standardizedFileURL
        self.home = normalizedHome
        // The container root is not a writable application directory on a
        // normally sandboxed installation. Library permits private app data,
        // and this sibling stays outside the three roots replaced by import.
        let current = normalizedHome.appendingPathComponent("Library/.EagleIdentityMigration", isDirectory: true)
        let legacy = normalizedHome.appendingPathComponent(".EagleIdentityMigration", isDirectory: true)
        var legacyInfo = stat()
        let legacyResult = lstat(legacy.path, &legacyInfo)
        let legacyError = errno
        var currentInfo = stat()
        let currentResult = lstat(current.path, &currentInfo)
        let currentError = errno
        // Retain any existing journal and setup marker at their original
        // location. Never silently replace a previous workspace with a fresh
        // profile, or choose between two conflicting recovery locations.
        self.workspace = legacyResult == 0 ? legacy : current
        if legacyResult == 0 && currentResult == 0 {
            self.workspaceSelectionFailure = .needsRecovery
        } else if (legacyResult != 0 && legacyError != ENOENT) ||
                    (currentResult != 0 && currentError != ENOENT) {
            self.workspaceSelectionFailure = .unavailable
        } else {
            self.workspaceSelectionFailure = nil
        }
        self.bundleIdentifier = bundleIdentifier
        self.defaults = defaults
        self.domainName = domainName ?? bundleIdentifier
        self.checkpoint = checkpoint
    }

    var setupComplete: Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard workspaceSelectionFailure == nil else { return false }
        return (try? readSmall(stateURL, maximumBytes: 128)) == Data("EagleIdentity/1\n".utf8)
    }

    func completeFreshInstall() throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        try ensureWorkspace()
        guard !entryExists(journalURL) else { throw Failure.needsRecovery }
        try atomicWrite(Data("EagleIdentity/1\n".utf8), to: stateURL)
    }

    func exportPackage(to destination: URL) throws -> Summary {
        Self.lock.lock(); defer { Self.lock.unlock() }
        try Task.checkCancellation()
        try ensureWorkspace()
        guard !entryExists(journalURL),
              [Self.legacyIdentifier, Self.newIdentifier].contains(bundleIdentifier),
              destination.isFileURL,
              !Self.roots.contains(where: {
                  destination.standardizedFileURL.path.hasPrefix(home.appendingPathComponent($0).path + "/")
              }) else { throw Failure.unavailable }
        let before = try inventory()
        let total = try totalBytes(before)
        // Snapshot, opaque chunk staging and final package coexist until
        // publication. Account for all three copies before starting.
        try requireSpace(total * 3 + 32 * 1_024 * 1_024)
        let originalDomain = defaults.persistentDomain(forName: domainName) ?? [:]
        let portable = try EagleMigrationDataPolicy.portablePreferences(
            originalDomain, sourceHome: home.path, targetHome: home.path
        )
        let preferences = try plist(portable)
        let work = workspace.appendingPathComponent("Export-" + UUID().uuidString, isDirectory: true)
        try makeDirectory(work)
        defer { try? fm.removeItem(at: work) }
        let snapshot = work.appendingPathComponent("Snapshot", isDirectory: true)
        try makeDirectory(snapshot)
        for root in Self.roots { try makeDirectory(snapshot.appendingPathComponent(root)) }
        for path in before.keys.sorted() {
            try Task.checkCancellation()
            try checkpoint("copy:" + path)
            let source = home.appendingPathComponent(path)
            let target = snapshot.appendingPathComponent(path)
            if before[path]?.digest == nil {
                try makeDirectory(target)
            } else {
                try makeDirectory(target.deletingLastPathComponent())
                if before[path]?.size == 0 {
                    let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                                  mode_t(0o600))
                    guard fd >= 0 else { throw Failure.unavailable }
                    let synced = fsync(fd) == 0
                    let closed = close(fd) == 0
                    guard synced && closed else { throw Failure.unavailable }
                } else {
                    _ = try EagleBoundedDownloadedData.copyLocalFile(
                        source, to: target, maximumBytes: Int(Self.maximumBytes)
                    )
                }
                guard try fingerprint(target).digest == before[path]?.digest else {
                    throw Failure.changedDuringExport
                }
            }
        }
        try atomicWrite(preferences, to: snapshot.appendingPathComponent("Preferences.plist"))
        try checkpoint("exportSnapshot")
        guard try inventory() == before,
              NSDictionary(dictionary: defaults.persistentDomain(forName: domainName) ?? [:])
                .isEqual(to: originalDomain) else { throw Failure.changedDuringExport }
        _ = try EagleMigrationArchive.write(
            snapshot: snapshot, sourceIdentifier: bundleIdentifier, sourceHome: home.path, to: destination
        )
        // The codec published a new destination exclusively. Keep its local
        // receipt so a late source mutation cannot strand a private package
        // that the export UI never received. Replacements remain untouched.
        guard let packageIdentity = EagleOwnedFileIdentity(regularFileAt: destination) else {
            throw Failure.unavailable
        }
        var exportComplete = false
        defer { if !exportComplete { packageIdentity.removeIfOwned(at: destination) } }
        try checkpoint("afterArchivePublished")
        // Catch a late writer before publishing success. Never remove an older
        // archive: the UI supplies a new owned destination for every attempt.
        guard try inventory() == before,
              NSDictionary(dictionary: defaults.persistentDomain(forName: domainName) ?? [:])
                .isEqual(to: originalDomain) else { throw Failure.changedDuringExport }
        exportComplete = true
        return Summary(fileCount: before.values.filter { $0.digest != nil }.count, byteCount: total)
    }

    func importPackage(from package: URL) throws -> Summary {
        Self.lock.lock(); defer { Self.lock.unlock() }
        try Task.checkCancellation()
        try ensureWorkspace()
        guard bundleIdentifier == Self.newIdentifier, !setupComplete else { throw Failure.alreadyStarted }
        guard !entryExists(journalURL) else { throw Failure.needsRecovery }
        let packageInfo = try fingerprint(package)
        guard packageInfo.digest != nil else { throw Failure.invalidData }
        try requireSpace(packageInfo.size * 2 + 96 * 1_024 * 1_024)
        let transaction = "Import-" + UUID().uuidString
        let work = workspace.appendingPathComponent(transaction, isDirectory: true)
        try makeDirectory(work)
        let incoming = work.appendingPathComponent("Incoming", isDirectory: true)
        var journalCreated = false
        var committedSummary: Summary?
        do {
            let manifest = try EagleMigrationArchive.extract(from: package, to: incoming)
            guard [Self.legacyIdentifier, Self.newIdentifier].contains(manifest.sourceIdentifier),
                  manifest.sourceHome.hasPrefix("/"), !manifest.sourceHome.contains("\0"),
                  !manifest.sourceHome.split(separator: "/").contains("..") else { throw Failure.invalidData }
            guard !manifest.files.contains(where: { Self.isRuntimeFile($0.path) }) else {
                throw Failure.invalidData
            }
            let preferencesURL = incoming.appendingPathComponent("Preferences.plist")
            let raw = try readSmall(preferencesURL, maximumBytes: 32 * 1_024 * 1_024)
            guard let domain = try PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any]
            else { throw Failure.invalidData }
            let portable = try EagleMigrationDataPolicy.portablePreferences(
                domain, sourceHome: manifest.sourceHome, targetHome: home.path
            )
            try EagleMigrationDataPolicy.remapStagedFiles(
                at: incoming, sourceHome: manifest.sourceHome, targetHome: home.path
            )
            let stagedFiles = try inventory(at: incoming).filter { $0.value.digest != nil }
            let previousDomain = defaults.persistentDomain(forName: domainName)
            try atomicWrite(try plist(previousDomain ?? [:]), to: work.appendingPathComponent("PreviousPreferences.plist"))
            try atomicWrite(try plist(portable), to: work.appendingPathComponent("ImportedPreferences.plist"))
            committedSummary = Summary(fileCount: manifest.files.count,
                                       byteCount: manifest.files.reduce(Int64(0)) { $0 + $1.size })
            var roots: [RootReceipt] = []
            for relative in Self.roots {
                let target = home.appendingPathComponent(relative, isDirectory: true)
                let staged = incoming.appendingPathComponent(relative, isDirectory: true)
                let old = try directoryIdentityIfPresent(target)
                guard let next = try directoryIdentityIfPresent(staged) else { throw Failure.invalidData }
                roots.append(RootReceipt(path: relative, previous: old, incoming: next))
            }
            var journal = Journal(version: 1, transaction: transaction, committed: false,
                                  roots: roots, hadPreferences: previousDomain != nil)
            try writeJournal(journal)
            journalCreated = true
            try checkpoint("journal")
            try makeDirectory(work.appendingPathComponent("Previous", isDirectory: true))
            for receipt in roots {
                try Task.checkCancellation()
                let target = home.appendingPathComponent(receipt.path, isDirectory: true)
                let backup = work.appendingPathComponent("Previous/" + receipt.path, isDirectory: true)
                let staged = incoming.appendingPathComponent(receipt.path, isDirectory: true)
                try makeDirectory(target.deletingLastPathComponent())
                try makeDirectory(backup.deletingLastPathComponent())
                guard try directoryIdentityIfPresent(target) == receipt.previous,
                      try directoryIdentityIfPresent(staged) == receipt.incoming else { throw Failure.unavailable }
                if receipt.previous != nil { try fm.moveItem(at: target, to: backup) }
                try fm.moveItem(at: staged, to: target)
                guard try directoryIdentityIfPresent(target) == receipt.incoming else { throw Failure.unavailable }
                try syncDirectory(target.deletingLastPathComponent())
                try syncDirectory(backup.deletingLastPathComponent())
                try checkpoint("root:" + receipt.path)
            }
            guard try inventory().filter({ $0.value.digest != nil }) == stagedFiles else {
                throw Failure.unavailable
            }
            try Task.checkCancellation()
            defaults.setPersistentDomain(portable, forName: domainName)
            guard defaults.synchronize(), NSDictionary(dictionary: defaults.persistentDomain(forName: domainName) ?? [:])
                .isEqual(to: portable) else { throw Failure.unavailable }
            try checkpoint("preferences")
            journal.committed = true
            try writeJournal(journal)
            try checkpoint("committed")
            try atomicWrite(Data("EagleIdentity/1\n".utf8), to: stateURL)
            // The previous roots and preferences remain in this private
            // transaction directory. Only the journal pointer is retired.
            try retireJournal()
            return committedSummary ?? Summary(fileCount: 0, byteCount: 0)
        } catch {
            // The atomic rename can succeed before a later fsync reports an
            // error. A published journal still owns its work directory.
            if journalCreated || entryExists(journalURL) {
                do { try recoverInterruptedImport() }
                catch { throw Failure.needsRecovery }
                if setupComplete {
                    // A committed import is successful even if its final
                    // setup marker initially failed and recovery finished it.
                    return committedSummary ?? Summary(fileCount: 0, byteCount: 0)
                }
            } else {
                try? fm.removeItem(at: work)
            }
            throw error
        }
    }

    /// Must run before any feature singleton opens the imported stores.
    func recoverInterruptedImport() throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        try ensureWorkspace()
        guard entryExists(journalURL) else { return }
        let data = try readSmall(journalURL, maximumBytes: 64 * 1_024)
        guard let journal = try? JSONDecoder().decode(Journal.self, from: data), journal.version == 1,
              journal.transaction.hasPrefix("Import-"),
              UUID(uuidString: String(journal.transaction.dropFirst(7))) != nil,
              journal.roots.map(\.path) == Self.roots else { throw Failure.needsRecovery }
        // SetupComplete was durably published before the app could open.
        // A residual journal is bookkeeping, not permission to overwrite
        // preferences the user may have changed since that first launch.
        if setupComplete {
            guard journal.committed else { throw Failure.needsRecovery }
            try retireJournal()
            return
        }
        let work = workspace.appendingPathComponent(journal.transaction, isDirectory: true)
        guard try directoryIdentityIfPresent(work) != nil else { throw Failure.needsRecovery }
        if journal.committed {
            for receipt in journal.roots {
                guard try directoryIdentityIfPresent(home.appendingPathComponent(receipt.path)) == receipt.incoming
                else { throw Failure.needsRecovery }
            }
            let imported = try readSmall(work.appendingPathComponent("ImportedPreferences.plist"),
                                         maximumBytes: 32 * 1_024 * 1_024)
            guard let domain = try PropertyListSerialization.propertyList(from: imported, format: nil) as? [String: Any]
            else { throw Failure.needsRecovery }
            defaults.setPersistentDomain(domain, forName: domainName)
            guard defaults.synchronize(), NSDictionary(dictionary: defaults.persistentDomain(forName: domainName) ?? [:])
                .isEqual(to: domain) else { throw Failure.needsRecovery }
            try atomicWrite(Data("EagleIdentity/1\n".utf8), to: stateURL)
            try retireJournal()
            return
        }
        for receipt in journal.roots.reversed() {
            let target = home.appendingPathComponent(receipt.path, isDirectory: true)
            let backup = work.appendingPathComponent("Previous/" + receipt.path, isDirectory: true)
            let current = try directoryIdentityIfPresent(target)
            let old = try directoryIdentityIfPresent(backup)
            if let expected = receipt.previous {
                if old == expected {
                    if let current {
                        guard current == receipt.incoming else { throw Failure.needsRecovery }
                        try preserveAbandoned(target, work: work, relative: receipt.path)
                    }
                    try fm.moveItem(at: backup, to: target)
                } else {
                    guard old == nil, current == expected else { throw Failure.needsRecovery }
                }
            } else if let current {
                guard old == nil, current == receipt.incoming else { throw Failure.needsRecovery }
                try preserveAbandoned(target, work: work, relative: receipt.path)
            }
            try syncDirectory(target.deletingLastPathComponent())
        }
        let previous = try readSmall(work.appendingPathComponent("PreviousPreferences.plist"),
                                     maximumBytes: 32 * 1_024 * 1_024)
        guard let domain = try PropertyListSerialization.propertyList(from: previous, format: nil) as? [String: Any]
        else { throw Failure.needsRecovery }
        if journal.hadPreferences { defaults.setPersistentDomain(domain, forName: domainName) }
        else { defaults.removePersistentDomain(forName: domainName) }
        guard defaults.synchronize(), NSDictionary(dictionary: defaults.persistentDomain(forName: domainName) ?? [:])
            .isEqual(to: journal.hadPreferences ? domain : [:]) else { throw Failure.needsRecovery }
        try fm.removeItem(at: journalURL)
        try syncDirectory(workspace)
    }

    private func preserveAbandoned(_ target: URL, work: URL, relative: String) throws {
        let abandoned = work.appendingPathComponent("Interrupted/" + relative, isDirectory: true)
        try makeDirectory(abandoned.deletingLastPathComponent())
        guard !entryExists(abandoned) else { throw Failure.needsRecovery }
        try fm.moveItem(at: target, to: abandoned)
    }

    private func writeJournal(_ journal: Journal) throws {
        try atomicWrite(try JSONEncoder().encode(journal), to: journalURL)
    }

    private func retireJournal() throws {
        if entryExists(journalURL) { try fm.removeItem(at: journalURL) }
        guard !entryExists(journalURL) else { throw Failure.needsRecovery }
        try syncDirectory(workspace)
    }

    private func ensureWorkspace() throws {
        if let failure = workspaceSelectionFailure { throw failure }
        guard home.isFileURL, try directoryIdentityIfPresent(home) != nil else { throw Failure.unavailable }
        if entryExists(home.appendingPathComponent("Library")) {
            guard try directoryIdentityIfPresent(home.appendingPathComponent("Library")) != nil else {
                throw Failure.unavailable
            }
        }
        try makeDirectory(workspace)
    }

    private func makeDirectory(_ url: URL) throws {
        if try directoryIdentityIfPresent(url) != nil { return }
        let parent = url.deletingLastPathComponent()
        guard parent != url else { throw Failure.unavailable }
        if parent.standardizedFileURL.path.hasPrefix(home.path + "/") { try makeDirectory(parent) }
        else if parent != home && url != home { throw Failure.unavailable }
        try fm.createDirectory(at: url, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        guard try directoryIdentityIfPresent(url) != nil else { throw Failure.unavailable }
    }

    private func directoryIdentityIfPresent(_ url: URL) throws -> Identity? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw Failure.unavailable
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), info.st_uid == geteuid() else {
            throw Failure.unavailable
        }
        return Identity(info)
    }

    private func entryExists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || errno != ENOENT
    }

    private func readSmall(_ url: URL, maximumBytes: Int) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { _ = close(fd) }
        return try EagleBoundedDownloadedData.read(descriptor: fd, maximumBytes: maximumBytes)
    }

    private func plist(_ value: [String: Any]) throws -> Data {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        guard data.count <= 32 * 1_024 * 1_024 else { throw Failure.invalidData }
        return data
    }

    private func atomicWrite(_ data: Data, to url: URL) throws {
        try makeDirectory(url.deletingLastPathComponent())
        guard !entryExists(url) || (try? fingerprint(url).digest) != nil else { throw Failure.unavailable }
        try data.write(to: url, options: .atomic)
        if url == journalURL { try checkpoint("journalPublished") }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { _ = close(fd) }
        guard fsync(fd) == 0 else { throw Failure.unavailable }
        try syncDirectory(url.deletingLastPathComponent())
    }

    private func syncDirectory(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { _ = close(fd) }
        guard fsync(fd) == 0 else { throw Failure.unavailable }
    }

    private func requireSpace(_ bytes: Int64) throws {
        let attributes = try fm.attributesOfFileSystem(forPath: home.path)
        guard let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value, free >= bytes else {
            throw Failure.insufficientSpace
        }
    }

    private func inventory(at base: URL? = nil) throws -> [String: Fingerprint] {
        let base = base ?? home
        var result: [String: Fingerprint] = [:]
        var total: Int64 = 0
        for root in Self.roots {
            let url = base.appendingPathComponent(root, isDirectory: true)
            guard try directoryIdentityIfPresent(url) != nil else { continue }
            result[root] = try fingerprint(url)
            var enumerationError: Error?
            guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil,
                errorHandler: { _, error in enumerationError = error; return false }) else { throw Failure.unavailable }
            let prefix = url.resolvingSymlinksInPath().path + "/"
            for case let file as URL in enumerator {
                try Task.checkCancellation()
                // Foundation may enumerate /var as /private/var. Derive the
                // suffix from the canonical root, never from string lengths
                // belonging to a different spelling of the container.
                let canonical = file.resolvingSymlinksInPath().path
                guard canonical.hasPrefix(prefix) else { throw Failure.unavailable }
                let path = root + "/" + String(canonical.dropFirst(prefix.count))
                if Self.isRuntimeFile(path) { enumerator.skipDescendants(); continue }
                guard result.count < Self.maximumFiles else { throw Failure.invalidData }
                let fingerprint = try fingerprint(file)
                result[path] = fingerprint
                total += fingerprint.digest == nil ? 0 : fingerprint.size
                guard total <= Self.maximumBytes else { throw Failure.invalidData }
            }
            if enumerationError != nil { throw Failure.unavailable }
        }
        return result
    }

    private static func isRuntimeFile(_ path: String) -> Bool {
        if path == "Library/Application Support/eagle-file-carrier.bookmark" { return true }
        let parts = path.split(separator: "/").map(String.init)
        if parts.first == "Documents", parts.count > 1 {
            let name = parts[1].lowercased()
            if name.hasPrefix("kernelcache") || name.hasPrefix(".kernelcache") { return true }
            if path.lowercased().hasSuffix(".eaglemigration") { return true }
        }
        if parts.count > 2, parts[0] == "Library", parts[1] == "Caches" {
            if parts[2].hasPrefix("com.apple.") || ["WebKit", "Snapshots"].contains(parts[2]) { return true }
        }
        return parts.last == ".DS_Store"
    }

    private func totalBytes(_ inventory: [String: Fingerprint]) throws -> Int64 {
        let total = inventory.values.reduce(Int64(0)) { $0 + ($1.digest == nil ? 0 : $1.size) }
        guard total <= Self.maximumBytes else { throw Failure.invalidData }
        return total
    }

    private func fingerprint(_ url: URL) throws -> Fingerprint {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw Failure.unavailable }
        let mode = info.st_mode & mode_t(S_IFMT)
        guard mode == mode_t(S_IFDIR) || (mode == mode_t(S_IFREG) && info.st_nlink == 1),
              info.st_size >= 0, info.st_size <= Self.maximumBytes else { throw Failure.unavailable }
        var digest: String?
        if mode == mode_t(S_IFREG) {
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw Failure.unavailable }
            defer { _ = close(fd) }
            var opened = stat()
            guard fstat(fd, &opened) == 0, Identity(opened) == Identity(info) else { throw Failure.changedDuringExport }
            var hasher = SHA256()
            var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
            var count: Int64 = 0
            while true {
                try Task.checkCancellation()
                let got = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                if got < 0 { if errno == EINTR { continue }; throw Failure.unavailable }
                if got == 0 { break }
                count += Int64(got)
                guard count <= info.st_size else { throw Failure.changedDuringExport }
                hasher.update(data: Data(buffer.prefix(got)))
            }
            var after = stat()
            guard count == info.st_size, fstat(fd, &after) == 0,
                  after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
                  after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
                  after.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
                  after.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec else { throw Failure.changedDuringExport }
            digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
        return Fingerprint(identity: Identity(info), size: Int64(info.st_size),
                           modifiedSeconds: Int64(info.st_mtimespec.tv_sec), modifiedNanos: Int64(info.st_mtimespec.tv_nsec),
                           changedSeconds: Int64(info.st_ctimespec.tv_sec), changedNanos: Int64(info.st_ctimespec.tv_nsec),
                           digest: digest)
    }
}
