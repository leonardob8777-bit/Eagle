import Combine
import Darwin
import Foundation

/// The main actor publishes provider readiness; the file worker reads the same
/// verified carrier generation without consulting SwiftUI state off actor.
nonisolated final class EagleHotd0gWalletCardLease: @unchecked Sendable {
    private let lock = NSLock()
    private var verifiedGeneration: UInt64?

    func set(_ generation: UInt64?) {
        lock.lock(); defer { lock.unlock() }
        verifiedGeneration = generation
    }

    func expectedGeneration(for transport: EagleHotd0gTransport) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard transport.hasCarrier, let verifiedGeneration,
              verifiedGeneration == transport.generation else { return nil }
        return verifiedGeneration
    }

    func admits(_ transport: EagleHotd0gTransport) -> Bool {
        expectedGeneration(for: transport) != nil
    }
}

/// A separate Card file route for releases outside DarkSword Prepare. The
/// exact Wallet directory and one complete artwork file must be readable
/// before any Card action is admitted. It does not change Prepare readiness.
@MainActor
private final class EagleHotd0gWalletCardSession {
    let objectWillChange = ObservableObjectPublisher()
    weak var access: EagleWalletCardAccess?
    let lease = EagleHotd0gWalletCardLease()

    private var verifiedWriteGeneration: UInt64?
    private var probeID = UUID()
    private var probingGeneration: UInt64?

    var isReady: Bool {
        EagleHotd0gAccessState.shared.hasCarrier &&
            lease.admits(EagleHotd0gTransport.shared)
    }

    var canMutate: Bool {
        isReady && verifiedWriteGeneration == EagleHotd0gTransport.shared.generation
    }

    func refresh() {
        let transport = EagleHotd0gTransport.shared
        let generation = transport.generation
        if EagleHotd0gAccessState.shared.hasCarrier,
           probingGeneration == generation { return }
        let request = UUID()
        probeID = request
        probingGeneration = EagleHotd0gAccessState.shared.hasCarrier ? generation : nil
        verifiedWriteGeneration = nil
        lease.set(nil)
        access?.invalidateProviderSession()
        guard EagleHotd0gAccessState.shared.hasCarrier else { return }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let verified = EagleHotd0gWalletCardProvider.probe(
                transport: transport, generation: generation
            )
            DispatchQueue.main.async {
                guard let self, self.probeID == request,
                      EagleHotd0gAccessState.shared.hasCarrier,
                      transport.generation == generation else { return }
                self.probingGeneration = nil
                self.verifiedWriteGeneration = verified.writable ? generation : nil
                self.lease.set(verified.readable ? generation : nil)
                if let stage = verified.stage {
                    EagleHotd0gAccessState.shared.recordCardProbe(
                        EagleHotd0gTransport.Failure(stage: stage, code: nil)
                    )
                } else {
                    EagleHotd0gAccessState.shared.clearCardProbe()
                }
                self.access?.invalidateProviderSession()
            }
        }
    }
}

nonisolated enum EagleHotd0gWalletCardProvider {
    struct ProbeResult: Sendable {
        let readable: Bool
        let writable: Bool
        let stage: String?
    }

    static let cardsRoot = "/private/var/mobile/Library/Passes/Cards"
    static let maximumArtworkBytes = 16 * 1024 * 1024
    static let maximumDocumentBytes = 512 * 1024
    private static let pngSignature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]

    @MainActor
    static func make() -> EagleWalletCardAccess {
        let session = EagleHotd0gWalletCardSession()
        let transport = EagleHotd0gTransport.shared
        let lease = session.lease
        let files = fileAccess(transport: transport, lease: lease)
        let access = EagleWalletCardAccess(
            objectWillChange: session.objectWillChange,
            files: files,
            discoveryReadiness: { session.isReady },
            mutationReadiness: { session.canMutate },
            restartInterface: { EagleAccessManager.shared.respring() },
            providerIdentifier: "hotd0g-card",
            backupLocation: { target in backupPath(for: target) },
            refreshAccessProbe: { session.refresh() },
            canRefreshProbe: {
                !EagleWalletCardOperationGate.shared.isBusy &&
                    !EaglePasscodeOperationGate.shared.isBusy
            },
            canOverwriteArtwork: { path in
                guard let generation = lease.expectedGeneration(for: transport),
                      let limit = walletLimit(path, writing: true),
                      limit == maximumArtworkBytes else { return false }
                return (try? transport.canOverwriteExisting(
                    path: path, maxBytes: limit, expectedGeneration: generation
                )) == true && lease.admits(transport)
            },
            scanCards: {
                guard let generation = lease.expectedGeneration(for: transport) else {
                    return EagleWalletCardScanResult(cards: [], status: .unreadable)
                }
                let result = scan(transport: transport, generation: generation)
                return transport.generation == generation ? result :
                    EagleWalletCardScanResult(cards: [], status: .unreadable)
            },
            makeFileSession: {
                let generation = lease.expectedGeneration(for: transport)
                let pinned = EagleHotd0gWalletCardLease()
                pinned.set(generation)
                return EagleWalletCardFileSession(
                    files: fileAccess(transport: transport, lease: pinned),
                    isCurrent: { pinned.admits(transport) },
                    backupLocation: { target in
                        guard let generation, pinned.admits(transport) else {
                            return "/invalid-eagle-card-context/expired.backup"
                        }
                        return backupPath(for: target, transport: transport, generation: generation)
                    },
                    canOverwriteArtwork: { path in
                        guard let generation = pinned.expectedGeneration(for: transport),
                              let limit = walletLimit(path, writing: true),
                              limit == maximumArtworkBytes else { return false }
                        return (try? transport.canOverwriteExisting(
                            path: path, maxBytes: limit, expectedGeneration: generation
                        )) == true && pinned.admits(transport)
                    }
                )
            }
        )
        session.access = access
        return access
    }

    private nonisolated static func fileAccess(
        transport: EagleHotd0gTransport, lease: EagleHotd0gWalletCardLease
    ) -> EagleWalletCardFileAccess {
        var files = EagleWalletCardFileAccess(
            vfsReady: { lease.admits(transport) },
            vfsRead: { path, maximumSize in
                guard let generation = lease.expectedGeneration(for: transport) else { return nil }
                return read(path: path, maximumSize: maximumSize,
                            transport: transport, generation: generation)
            },
            vfsWrite: { path, data in
                guard let generation = lease.expectedGeneration(for: transport) else { return false }
                return write(path: path, data: data,
                             transport: transport, generation: generation)
            },
            vfsFileSize: { path in
                guard let generation = lease.expectedGeneration(for: transport) else { return -1 }
                return size(path: path, transport: transport, generation: generation)
            }
        )
        // Never let the legacy local-first atomic rename bypass the transport's
        // O_NOFOLLOW/existing-inode checks for a protected Wallet target.
        files.completeRead = { path, maximumSize in
            guard let generation = lease.expectedGeneration(for: transport) else { return nil }
            return read(path: path, maximumSize: maximumSize,
                        transport: transport, generation: generation)
        }
        files.checkedWrite = { path, data in
            guard let generation = lease.expectedGeneration(for: transport) else { return false }
            return write(path: path, data: data,
                         transport: transport, generation: generation)
        }
        files.checkedIdentity = { path in
            guard walletLimit(path, writing: false) != nil,
                  let generation = lease.expectedGeneration(for: transport),
                  let identity = try? transport.fileIdentity(
                    path: path, expectedGeneration: generation
                  ) else { return nil }
            return .init(device: identity.device, inode: identity.inode)
        }
        files.readExistingAllowEmpty = { path, maximumSize, expected in
            guard maximumSize > 0,
                  let limit = walletLimit(path, writing: false),
                  let generation = lease.expectedGeneration(for: transport) else { return nil }
            return try? transport.readExact(
                path: path, maxBytes: min(maximumSize, limit),
                expectedGeneration: generation, allowEmpty: true,
                expectedIdentity: .init(device: expected.device, inode: expected.inode)
            )
        }
        files.writeExistingMatchingIdentity = { path, data, expected, allowEmptyTarget in
            guard !data.isEmpty,
                  let limit = walletLimit(path, writing: true), data.count <= limit,
                  let generation = lease.expectedGeneration(for: transport) else { return false }
            do {
                try transport.overwriteExisting(
                    path: path, data: data, maxBytes: limit,
                    expectedGeneration: generation, allowEmptyTarget: allowEmptyTarget,
                    expectedIdentity: .init(device: expected.device, inode: expected.inode)
                )
                return true
            } catch {
                return false
            }
        }
        return files
    }

    /// Keep both fixed providers behind one observable surface. Compatibility
    /// metadata can become available after a scene first captures `live`.
    @MainActor
    static func selectLive() -> EagleWalletCardAccess {
        let manager = EagleAccessManager.shared
        let prepared = EagleWalletCardAccess.legacy(manager: manager)
        let alternative = make()
        return .routing(prepared: prepared, alternative: alternative, prefersPrepared: {
            // A verified alternative remains usable until Prepare is ready;
            // merely warming metadata must not revoke its working access.
            guard !alternative.canDiscover || manager.sbxready else { return false }
            return hasPreparedRoute()
        }, observe: [manager.objectWillChange])
    }

    @MainActor
    private static func hasPreparedRoute() -> Bool {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(),
            systemBuild: eagleSystemBuild()
        )
        guard let route = EagleAccessComposition.select(for: context),
              route.scope == .fullPrepare,
              EaglePrepareEngineRegistry.make(for: route) != nil else {
            return false
        }
        return true
    }

    nonisolated static func probe(
        transport: EagleHotd0gTransport,
        generation: UInt64
    ) -> ProbeResult {
        do {
            try transport.grantDirectory(path: cardsRoot, expectedGeneration: generation)
            guard transport.generation == generation else {
                return ProbeResult(readable: false, writable: false, stage: "card-carrier-changed")
            }
            let result = scan(transport: transport, generation: generation)
            guard case .found = result.status else {
                let stage: String
                switch result.status {
                case .found: stage = "card-discovery"
                case .emptyVerified: stage = "card-no-artwork"
                case .unreadable: stage = "card-discovery"
                case .unknownLayout: stage = "card-layout"
                }
                return ProbeResult(readable: false, writable: false, stage: stage)
            }
            var readable = false
            var writable = false
            // A readable directory or filename is not evidence that Card can
            // preserve the exact original bytes before a future write.
            for card in result.cards.prefix(128) {
                guard let size = try? transport.fileSize(
                        path: card.imgpath, expectedGeneration: generation
                      ),
                      size > 0, size <= Int64(maximumArtworkBytes),
                      let bytes = try? transport.readExact(
                        path: card.imgpath, maxBytes: maximumArtworkBytes,
                        expectedGeneration: generation
                      ) else { continue }
                if transport.generation == generation,
                   bytes.count == Int(size), bytes.starts(with: pngSignature) {
                    readable = true
                    if (try? transport.canOverwriteExisting(
                        path: card.imgpath, maxBytes: maximumArtworkBytes,
                        expectedGeneration: generation
                    )) == true {
                        writable = true
                        break
                    }
                }
            }
            return ProbeResult(
                readable: readable, writable: writable,
                stage: !readable ? "card-artwork-read" : writable ? nil : "card-artwork-write"
            )
        } catch let error as EagleHotd0gTransport.Failure {
            let allowed: Set<String> = [
                "no-inode", "scope", "resolved-path", "consume", "open", "timeout"
            ]
            let detail = allowed.contains(error.stage) ? error.stage : "other"
            return ProbeResult(
                readable: false, writable: false, stage: "card-grant-" + detail
            )
        } catch {
            return ProbeResult(readable: false, writable: false, stage: "card-grant-other")
        }
    }

    private nonisolated static func scan(
        transport: EagleHotd0gTransport, generation: UInt64
    ) -> EagleWalletCardScanResult {
        var remainingCalls = 512
        var remainingEntries = 4_096
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        return EagleWalletCardDiscovery(
            roots: [cardsRoot], passDirectories: [],
            listEntries: { path in
                guard remainingCalls > 0, remainingEntries > 0,
                      ProcessInfo.processInfo.systemUptime < deadline else {
                    throw EagleHotd0gTransport.Failure(stage: "card-discovery-budget", code: nil)
                }
                remainingCalls -= 1
                let names = try transport.listDirectory(
                    path: path, maxEntries: min(1_024, remainingEntries),
                    expectedGeneration: generation
                )
                remainingEntries -= names.count
                return names
            }
        ).scanDetailed()
    }

    /// The first choice is recorded before any backup is written. A later
    /// Wallet-side `.backup` must never redirect Restore away from the original
    /// that Eagle actually preserved in its private store.
    nonisolated static func worker(
        files: EagleWalletCardFileAccess, card: EagleWalletCard
    ) -> EagleHotd0gWalletCardWorker {
        let document = card.dirpath + "/pass.json"
        return EagleHotd0gWalletCardWorker(
            files: files,
            artworkPath: card.imgpath,
            artworkBackup: backupPath(for: card.imgpath),
            documentPath: document,
            documentBackup: backupPath(for: document)
        )
    }

    nonisolated static func worker(
        context: EagleWalletCardOperationContext, card: EagleWalletCard
    ) -> EagleHotd0gWalletCardWorker {
        let document = card.dirpath + "/pass.json"
        return EagleHotd0gWalletCardWorker(
            files: context.files,
            artworkPath: card.imgpath,
            artworkBackup: context.backupPath(for: card.imgpath),
            documentPath: document,
            documentBackup: context.backupPath(for: document)
        )
    }

    /// The badge may check presence without choosing an original or reading
    /// every legacy backup. Apply/Restore performs the full provenance check.
    nonisolated static func hasPossibleBackup(
        for target: String, files: EagleWalletCardFileAccess
    ) -> Bool {
        let canonical = EagleHotd0gCardBackupLocator.canonicalTarget(target)
        guard walletLimit(canonical, writing: true) != nil else { return false }
        let privatePath = EagleHotd0gCardBackupLocator.privatePath(
            for: canonical, root: privateBackupRoot()
        )
        return files.vfsFileSize(privatePath) > 0 ||
            files.vfsFileSize(canonical + ".backup") > 0
    }

    nonisolated static func backupPath(for target: String) -> String {
        let transport = EagleHotd0gTransport.shared
        return backupPath(for: target, transport: transport, generation: transport.generation)
    }

    private nonisolated static func backupPath(
        for target: String, transport: EagleHotd0gTransport, generation: UInt64
    ) -> String {
        let canonical = EagleHotd0gCardBackupLocator.canonicalTarget(target)
        guard let limit = walletLimit(canonical, writing: true) else {
            return "/invalid-eagle-card-backup-selection/invalid-target"
        }
        return EagleHotd0gCardBackupLocator.resolve(
            target: canonical, root: privateBackupRoot(),
            readLegacy: { legacy in legacyBackupStatus(
                legacy, target: canonical, limit: limit,
                transport: transport, generation: generation
            ) }
        )
    }

    private nonisolated static func legacyBackupStatus(
        _ legacy: String, target: String, limit: Int,
        transport: EagleHotd0gTransport, generation: UInt64
    ) -> EagleHotd0gCardBackupLocator.LegacyStatus {
        var info = stat()
        let localFound = Darwin.lstat(legacy, &info) == 0
        let localError = errno
        guard transport.hasCarrier, transport.generation == generation else { return .uncertain }
        do {
            let size = try transport.fileSize(
                path: legacy, expectedGeneration: generation
            )
            guard size > 0, size <= Int64(limit),
                  let data = try? transport.readExact(
                    path: legacy, maxBytes: limit,
                    expectedGeneration: generation
                  ), Int64(data.count) == size,
                  transport.generation == generation else {
                return .uncertain
            }
            if target.hasSuffix("/pass.json") {
                return (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
                    ? .valid : .uncertain
            }
            return data.starts(with: pngSignature) ? .valid : .uncertain
        } catch let error as EagleHotd0gTransport.Failure {
            // Only a missing file after a successful parent grant proves that
            // no prior Wallet original exists. Any other error is uncertain.
            if !localFound, error.stage == "file-open", error.code == ENOENT,
               localError == ENOENT || localError == EACCES || localError == EPERM {
                return .absent
            }
            return .uncertain
        } catch {
            return .uncertain
        }
    }

    private nonisolated static func privateBackupRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EagleHotd0gCardOriginals", isDirectory: true)
    }

    private nonisolated static func isPrivateBackup(_ path: String) -> Bool {
        let root = privateBackupRoot().path + "/"
        guard path.hasPrefix(root) else { return false }
        let name = String(path.dropFirst(root.count))
        guard name.count == 71, name.hasSuffix(".backup") else { return false }
        return name.dropLast(7).utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    private nonisolated static func walletLimit(_ path: String, writing: Bool) -> Int? {
        let canonical = path.hasPrefix("/var/") ? "/private" + path : path
        guard canonical.hasPrefix(cardsRoot + "/"),
              !canonical.contains("//"),
              !canonical.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            return nil
        }
        let name = (canonical as NSString).lastPathComponent
        switch name {
        case "cardBackground@2x.png", "cardBackgroundCombined@2x.png",
             "cardBackgroundCombined-watch@2x.png": return maximumArtworkBytes
        case "pass.json": return maximumDocumentBytes
        case "cardBackground@2x.png.backup", "cardBackgroundCombined@2x.png.backup",
             "cardBackgroundCombined-watch@2x.png.backup":
            return writing ? nil : maximumArtworkBytes
        case "pass.json.backup": return writing ? nil : maximumDocumentBytes
        default: return nil
        }
    }

    private nonisolated static func size(
        path: String, transport: EagleHotd0gTransport, generation: UInt64
    ) -> Int64 {
        if isPrivateBackup(path) {
            var info = stat()
            guard Darwin.lstat(path, &info) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1 else { return -1 }
            return info.st_size
        }
        guard walletLimit(path, writing: false) != nil else { return -1 }
        return (try? transport.fileSize(path: path, expectedGeneration: generation)) ?? -1
    }

    private nonisolated static func read(
        path: String, maximumSize: Int, transport: EagleHotd0gTransport,
        generation: UInt64
    ) -> Data? {
        guard maximumSize > 0 else { return nil }
        if isPrivateBackup(path) {
            return try? EagleBoundedDownloadedData.read(
                at: URL(fileURLWithPath: path), maximumBytes: maximumSize
            )
        }
        guard let limit = walletLimit(path, writing: false) else { return nil }
        return try? transport.readExact(
            path: path, maxBytes: min(maximumSize, limit), expectedGeneration: generation
        )
    }

    private nonisolated static func write(
        path: String, data: Data, transport: EagleHotd0gTransport,
        generation: UInt64
    ) -> Bool {
        guard !data.isEmpty else { return false }
        if isPrivateBackup(path) {
            let root = privateBackupRoot()
            do {
                let parent = root.deletingLastPathComponent()
                var parentInfo = stat()
                guard Darwin.lstat(parent.path, &parentInfo) == 0,
                      parentInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
                try FileManager.default.createDirectory(
                    at: root, withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                var rootInfo = stat()
                guard Darwin.lstat(root.path, &rootInfo) == 0,
                      rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
            }
            let url = URL(fileURLWithPath: path)
            guard let owned = try? EagleBoundedDownloadedData.writeLocalData(
                data, to: url, maximumBytes: maximumArtworkBytes
            ) else { return false }
            #if os(iOS)
            do {
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
                     .posixPermissions: 0o600], ofItemAtPath: path
                )
            } catch {
                _ = owned.removeIfOwned(at: url)
                return false
            }
            #endif
            let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            var fileSynced = false
            if fd >= 0 {
                var info = stat()
                fileSynced = fstat(fd, &info) == 0 &&
                    EagleOwnedFileIdentity(info) == owned &&
                    fsync(fd) == 0
                _ = Darwin.close(fd)
            }
            let directory = Darwin.open(
                root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
            )
            let directorySynced = directory >= 0 && fsync(directory) == 0
            if directory >= 0 { _ = Darwin.close(directory) }
            guard fileSynced && directorySynced else {
                _ = owned.removeIfOwned(at: url)
                return false
            }
            return true
        }
        guard let limit = walletLimit(path, writing: true), data.count <= limit else { return false }
        do {
            try transport.overwriteExisting(
                path: path, data: data, maxBytes: limit,
                expectedGeneration: generation
            )
            return true
        } catch {
            return false
        }
    }
}

@MainActor
func eagleWalletCardLiveAccess() -> EagleWalletCardAccess {
    EagleHotd0gWalletCardProvider.selectLive()
}
