import Combine
import Foundation

/// A Card inventory and its file operations belong to one provider session.
/// Readiness alone cannot identify a replaced provider with the same flags.
struct EagleWalletCardProviderIdentity: Equatable, Sendable {
    let identifier: String
    let generation: UUID
}

nonisolated fileprivate final class EagleWalletCardSessionValidity: @unchecked Sendable {
    private let lock = NSLock()
    private var current = true
    private let validate: @Sendable () -> Bool
    init(validate: @escaping @Sendable () -> Bool = { true }) { self.validate = validate }
    var isCurrent: Bool {
        lock.lock(); let current = current; lock.unlock()
        return current && validate()
    }
    func invalidate() { lock.lock(); current = false; lock.unlock() }
}

nonisolated private final class EagleWalletCardReadinessFence: @unchecked Sendable {
    private let lock = NSLock()
    private var revision: UInt64 = 0
    func revoke() { lock.lock(); revision &+= 1; lock.unlock() }
    private func matches(_ value: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }; return revision == value
    }
    func capture() -> EagleWalletCardSessionValidity {
        lock.lock(); let value = revision; lock.unlock()
        return EagleWalletCardSessionValidity(validate: { self.matches(value) })
    }
}

/// One immutable file provider, with its existing native reservation when the
/// prepared route uses one. Transport-backed providers keep their own lease.
nonisolated struct EagleWalletCardFileSession {
    let files: EagleWalletCardFileAccess
    var reservation: EagleFileBrowserReadReservation? = nil
    var requiresReservation = false
    var isCurrent: @Sendable () -> Bool = { true }
    var backupLocation: (@Sendable (String) -> String)? = nil
    var canOverwriteArtwork: (@Sendable (String) -> Bool)? = nil
}

nonisolated fileprivate final class EagleWalletCardContextScope: @unchecked Sendable {
    private let lock = NSLock()
    private let validity: [EagleWalletCardSessionValidity]
    private let targets: Set<String>
    private let permitsMutation: Bool
    private let reservation: EagleFileBrowserReadReservation?
    private let requiresReservation: Bool
    private let sessionCurrent: @Sendable () -> Bool
    private var mutationStarted = false
    private var finished = false
    private var depths: [ObjectIdentifier: Int] = [:]

    init(validity: [EagleWalletCardSessionValidity], targets: Set<String>,
         session: EagleWalletCardFileSession) {
        self.validity = validity; self.targets = targets
        self.permitsMutation = !targets.isEmpty; self.reservation = session.reservation
        self.requiresReservation = session.requiresReservation
        self.sessionCurrent = session.isCurrent
    }

    private var providerCurrent: Bool { validity.allSatisfy(\.isCurrent) }
    var isCurrent: Bool {
        lock.lock(); defer { lock.unlock() }; return !finished && sessionCurrent() && providerCurrent
    }
    var canAccess: Bool {
        lock.lock(); defer { lock.unlock() }
        return !finished && sessionCurrent() && (mutationStarted || providerCurrent)
    }

    func begin(path: String, writing: Bool) -> Bool {
        let thread = ObjectIdentifier(Thread.current)
        lock.lock()
        guard !finished, sessionCurrent(), (mutationStarted || providerCurrent), !writing || permitsMutation else {
            lock.unlock(); return false
        }
        if let depth = depths[thread] {
            if writing && targets.contains(path) { mutationStarted = true }
            depths[thread] = depth + 1; lock.unlock(); return true
        }
        // Hold no state lock across native admission. Provider invalidation
        // remains responsive while a file operation is running.
        lock.unlock()
        if let reservation {
            guard reservation.begin(reservation.generation) else { return false }
        } else if requiresReservation { return false }
        lock.lock()
        guard !finished, sessionCurrent(), mutationStarted || providerCurrent else {
            lock.unlock(); reservation?.end(); return false
        }
        if writing && targets.contains(path) { mutationStarted = true }
        depths[thread] = 1; lock.unlock(); return true
    }

    func end() {
        let thread = ObjectIdentifier(Thread.current)
        lock.lock()
        guard let depth = depths[thread] else { lock.unlock(); return }
        if depth > 1 { depths[thread] = depth - 1; lock.unlock(); return }
        depths.removeValue(forKey: thread); lock.unlock(); reservation?.end()
    }

    func finish() { lock.lock(); finished = true; lock.unlock() }

    func perform<T>(path: String, writing: Bool = false, failure: T,
                    _ action: () -> T) -> T {
        guard begin(path: path, writing: writing) else { return failure }
        defer { end() }; return action()
    }

    func files(_ original: EagleWalletCardFileAccess) -> EagleWalletCardFileAccess {
        var result = EagleWalletCardFileAccess(
            vfsReady: { self.canAccess && original.vfsReady() },
            vfsRead: { path, maximum in
                self.perform(path: path, failure: nil) { original.vfsRead(path, maximum) }
            },
            vfsWrite: { path, data in
                self.perform(path: path, writing: true, failure: false) { original.vfsWrite(path, data) }
            },
            vfsFileSize: { path in
                self.perform(path: path, failure: -1) { original.vfsFileSize(path) }
            }
        )
        result.beginAccess = { self.begin(path: $0, writing: $1) }
        result.endAccess = { self.end() }
        if let read = original.completeRead {
            result.completeRead = { path, maximum in self.perform(path: path, failure: nil) { read(path, maximum) } }
        }
        if let write = original.checkedWrite {
            result.checkedWrite = { path, data in self.perform(path: path, writing: true, failure: false) { write(path, data) } }
        }
        if let identity = original.checkedIdentity {
            result.checkedIdentity = { path in self.perform(path: path, failure: nil) { identity(path) } }
        }
        if let read = original.readExistingAllowEmpty {
            result.readExistingAllowEmpty = { path, maximum, identity in
                self.perform(path: path, failure: nil) { read(path, maximum, identity) }
            }
        }
        if let write = original.writeExistingMatchingIdentity {
            result.writeExistingMatchingIdentity = { path, data, identity, allowEmpty in
                self.perform(path: path, writing: true, failure: false) { write(path, data, identity, allowEmpty) }
            }
        }
        return result
    }
}

/// Captured on the main actor, used unchanged by the entire scan or mutation.
/// Provider changes reject a pending write. Once a target write starts, the
/// same files stay available for readback/rollback; an obsolete native lease
/// still fails closed independently.
nonisolated final class EagleWalletCardOperationContext: @unchecked Sendable {
    let providerIdentity: EagleWalletCardProviderIdentity
    var providerIdentifier: String { providerIdentity.identifier }
    let files: EagleWalletCardFileAccess
    let scanCards: @Sendable () -> EagleWalletCardScanResult
    let canOverwriteArtwork: (@Sendable (String) -> Bool)?
    private let scope: EagleWalletCardContextScope
    private let backupLocation: @Sendable (String) -> String
    var isCurrent: Bool { scope.isCurrent }
    func finish() { scope.finish() }
    func backupPath(for target: String) -> String {
        guard scope.canAccess else { return "/invalid-eagle-card-context/expired.backup" }
        let path = backupLocation(target)
        return scope.canAccess ? path : "/invalid-eagle-card-context/expired.backup"
    }

    fileprivate init(identity: EagleWalletCardProviderIdentity,
                     session: EagleWalletCardFileSession,
                     validity: [EagleWalletCardSessionValidity],
                     targets: [String], backupLocation: @escaping @Sendable (String) -> String,
                     scan: @escaping @Sendable () -> EagleWalletCardScanResult,
                     canOverwrite: (@Sendable (String) -> Bool)?) {
        providerIdentity = identity; self.backupLocation = backupLocation
        let scope = EagleWalletCardContextScope(
            validity: validity, targets: Set(targets), session: session
        )
        self.scope = scope; files = scope.files(session.files)
        scanCards = {
            guard scope.isCurrent else { return .init(cards: [], status: .unreadable) }
            let result = scan()
            return scope.isCurrent ? result : .init(cards: [], status: .unreadable)
        }
        canOverwriteArtwork = canOverwrite.map { probe in
            { @Sendable path in scope.perform(path: path, failure: false) { probe(path) } }
        }
    }
}

/// Fixed providers retain their inventory, files and backup policy. The live
/// facade can select another fixed provider after compatibility metadata warms;
/// it never changes a context that a caller already captured.
@MainActor
final class EagleWalletCardAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let boundFiles: EagleWalletCardFileAccess
    var files: EagleWalletCardFileAccess { resolvedProvider()?.files ?? boundFiles }
    private let inventoryScan: @Sendable () -> EagleWalletCardScanResult
    private let makeInventoryScan: (() -> (@Sendable () -> EagleWalletCardScanResult))?
    /// Capture the current read session on the main actor before a worker
    /// starts. Fixed providers retain their original bound scanner.
    var scanCards: @Sendable () -> EagleWalletCardScanResult {
        if let provider = resolvedProvider() { return provider.scanCards }
        return makeInventoryScan?() ?? inventoryScan
    }
    /// Optional read-only preflight for one selected artwork file. Legacy
    /// DarkSword access keeps its existing readiness gate.
    private let boundCanOverwriteArtwork: (@Sendable (String) -> Bool)?
    var canOverwriteArtwork: (@Sendable (String) -> Bool)? {
        if let provider = resolvedProvider() { return provider.canOverwriteArtwork }
        return boundCanOverwriteArtwork
    }
    private let boundProviderIdentifier: String
    var providerIdentifier: String { resolvedProvider()?.providerIdentifier ?? boundProviderIdentifier }
    private let discoveryReadiness: () -> Bool
    private let mutationReadiness: () -> Bool
    private let restartInterface: () -> Void
    private let backupLocation: @Sendable (String) -> String
    private let refreshAccessProbe: (() -> Void)?
    private let canRefreshProbe: () -> Bool
    private var providerGeneration = UUID()
    private var contextValidity = EagleWalletCardSessionValidity()
    private var makeFileSession: (() -> EagleWalletCardFileSession)?
    private let sessionKey: (() -> String?)?
    private var observedSessionKey: String??
    private var observedReadiness: (discovery: Bool, mutation: Bool)?
    private var readinessFence: EagleWalletCardReadinessFence?
    private var selectProvider: (() -> EagleWalletCardAccess)?
    private var selectedProvider: EagleWalletCardAccess?
    private var selectedIdentity: EagleWalletCardProviderIdentity?
    private var observations: [AnyCancellable] = []

    var providerIdentity: EagleWalletCardProviderIdentity {
        _ = resolvedProvider()
        if selectProvider == nil { _ = synchronizeReadiness() }
        if let sessionKey {
            let key = sessionKey()
            if let observedSessionKey, observedSessionKey != key { renewContext() }
            observedSessionKey = .some(key)
        }
        return EagleWalletCardProviderIdentity(
            identifier: providerIdentifier, generation: providerGeneration
        )
    }

    var canDiscover: Bool { resolvedProvider()?.canDiscover ?? synchronizeReadiness().discovery }
    // Editing also needs discovery of the exact current card. A write-only
    // transport must never expose Apply or Restore through this surface.
    var canMutate: Bool { resolvedProvider()?.canMutate ?? synchronizeReadiness().mutation }

    /// Existing callers use this as their mutation gate. Keep it equivalent
    /// to the old sandbox gate while views move to named capabilities.
    var sandboxReady: Bool { canMutate }

    func backupPath(for target: String) -> String {
        resolvedProvider()?.backupPath(for: target) ?? backupLocation(target)
    }

    /// The legacy route has no separate probe. A file provider may refresh its
    /// exact Wallet access after the user changes its carrier.
    func refreshProbeIfNeeded() {
        if let provider = resolvedProvider() { provider.refreshProbeIfNeeded(); return }
        guard canRefreshProbe() else { return }
        if !canDiscover { refreshAccessProbe?() }
    }

    /// Explicit retry can recheck write access without clearing a readable
    /// Card inventory whenever a gallery is merely opened.
    func refreshProbe() {
        if let provider = resolvedProvider() { provider.refreshProbe(); return }
        guard canRefreshProbe() else { return }
        refreshAccessProbe?()
    }

    func admitsDiscovery(_ identity: EagleWalletCardProviderIdentity?) -> Bool {
        guard let identity else { return false }
        return canDiscover && providerIdentity == identity
    }

    func admitsMutation(_ identity: EagleWalletCardProviderIdentity?) -> Bool {
        guard let identity else { return false }
        return canMutate && providerIdentity == identity
    }

    init(
        objectWillChange: ObservableObjectPublisher,
        files: EagleWalletCardFileAccess,
        discoveryReadiness: @escaping () -> Bool,
        mutationReadiness: @escaping () -> Bool,
        restartInterface: @escaping () -> Void,
        providerIdentifier: String = "darksword",
        backupLocation: @escaping @Sendable (String) -> String = { $0 + ".backup" },
        refreshAccessProbe: (() -> Void)? = nil,
        canRefreshProbe: @escaping () -> Bool = { true },
        canOverwriteArtwork: (@Sendable (String) -> Bool)? = nil,
        scanCards: @escaping @Sendable () -> EagleWalletCardScanResult = {
            EagleWalletCardDiscovery().scanDetailed()
        },
        makeInventoryScan: (() -> (@Sendable () -> EagleWalletCardScanResult))? = nil,
        sessionKey: (() -> String?)? = nil,
        makeFileSession: (() -> EagleWalletCardFileSession)? = nil
    ) {
        self.objectWillChange = objectWillChange
        self.boundFiles = files
        self.inventoryScan = scanCards
        self.makeInventoryScan = makeInventoryScan
        self.boundCanOverwriteArtwork = canOverwriteArtwork
        self.boundProviderIdentifier = providerIdentifier
        self.discoveryReadiness = discoveryReadiness
        self.mutationReadiness = mutationReadiness
        self.restartInterface = restartInterface
        self.backupLocation = backupLocation
        self.refreshAccessProbe = refreshAccessProbe
        self.canRefreshProbe = canRefreshProbe
        self.sessionKey = sessionKey
        self.makeFileSession = makeFileSession
    }

    convenience init(
        objectWillChange: ObservableObjectPublisher,
        files: EagleWalletCardFileAccess,
        sandboxReadiness: @escaping () -> Bool,
        restartInterface: @escaping () -> Void
    ) {
        self.init(
            objectWillChange: objectWillChange,
            files: files,
            discoveryReadiness: sandboxReadiness,
            mutationReadiness: sandboxReadiness,
            restartInterface: restartInterface
        )
    }

    func respring() {
        if let provider = resolvedProvider() { provider.respring() }
        else { restartInterface() }
    }

    /// Renew only this provider's session. It invalidates in-flight scans and
    /// selections without changing its reader, files or DarkSword readiness.
    func invalidateProviderSession() {
        objectWillChange.send()
        renewContext()
    }

    private func renewContext() {
        contextValidity.invalidate()
        contextValidity = EagleWalletCardSessionValidity()
        providerGeneration = UUID()
    }

    private func synchronizeReadiness() -> (discovery: Bool, mutation: Bool) {
        let discovery = discoveryReadiness()
        let mutation = discovery && mutationReadiness()
        if let previous = observedReadiness,
           previous.discovery && !discovery || previous.mutation && !mutation {
            renewContext()
        }
        observedReadiness = (discovery, mutation)
        return (discovery, mutation)
    }

    private func resolvedProvider() -> EagleWalletCardAccess? {
        guard let selectProvider else { return nil }
        let provider = selectProvider()
        precondition(provider !== self && provider.selectProvider == nil)
        let identity = provider.providerIdentity
        if selectedProvider !== provider || selectedIdentity != identity {
            selectedProvider = provider; selectedIdentity = identity
            renewContext()
            // A getter may run while SwiftUI evaluates its body. Publish the
            // changed selection on the next main turn, never from that body.
            DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        }
        return provider
    }

    func refreshProviderSelection() { _ = resolvedProvider(); objectWillChange.send() }

    /// The same facade can serve several scenes. A view captures one context
    /// before dispatching, rather than resolving files and backups separately.
    func captureContext(expected: EagleWalletCardProviderIdentity? = nil,
                        mutationTargets: [String] = []) -> EagleWalletCardOperationContext? {
        let provider = resolvedProvider() ?? self
        let identity = providerIdentity
        guard canDiscover, expected == nil || expected == identity,
              mutationTargets.isEmpty || (expected != nil && canMutate) else { return nil }
        let session = provider.makeFileSession?() ?? .init(files: provider.boundFiles)
        let scanner = provider.makeInventoryScan?() ?? provider.inventoryScan
        guard identity == providerIdentity else { return nil }
        var validity = [contextValidity, provider.contextValidity]
        if let fence = provider.readinessFence { validity.append(fence.capture()) }
        return EagleWalletCardOperationContext(
            identity: identity, session: session,
            validity: validity,
            targets: mutationTargets, backupLocation: session.backupLocation ?? provider.backupLocation,
            scan: scanner, canOverwrite: session.canOverwriteArtwork ?? provider.boundCanOverwriteArtwork
        )
    }

    static func routing(prepared: EagleWalletCardAccess, alternative: EagleWalletCardAccess,
                        prefersPrepared: @escaping () -> Bool,
                        observe publishers: [ObservableObjectPublisher] = []) -> EagleWalletCardAccess {
        let selected = { prefersPrepared() ? prepared : alternative }
        let initial = selected()
        let facade = EagleWalletCardAccess(
            objectWillChange: ObservableObjectPublisher(), files: initial.boundFiles,
            discoveryReadiness: { false }, mutationReadiness: { false },
            restartInterface: {}, providerIdentifier: initial.boundProviderIdentifier
        )
        facade.selectProvider = selected; facade.selectedProvider = initial
        facade.selectedIdentity = initial.providerIdentity
        facade.observations = (publishers + [prepared.objectWillChange, alternative.objectWillChange]).map { publisher in
            publisher.receive(on: DispatchQueue.main).sink { [weak facade] _ in
                MainActor.assumeIsolated {
                    _ = facade?.resolvedProvider()
                    facade?.objectWillChange.send()
                }
            }
        }
        return facade
    }
}

extension EagleWalletCardAccess {
    static let live: EagleWalletCardAccess = eagleWalletCardLiveAccess()

    static func legacy(manager: EagleAccessManager) -> EagleWalletCardAccess {
        let access = EagleWalletCardAccess(
            objectWillChange: manager.objectWillChange,
            files: .legacy(manager: manager),
            discoveryReadiness: { manager.sbxready },
            mutationReadiness: { manager.sbxready },
            restartInterface: { manager.respring() },
            makeInventoryScan: {
                let snapshot = manager.fileBrowserReadSnapshot()
                return {
                    // Share the file browser's serial read queue. Each failed
                    // local listing takes one existing generation reservation;
                    // no second outer reservation surrounds the scan.
                    EagleFileBrowserReadWorker.queue.sync {
                        EagleWalletCardDiscovery(fallbackListEntries: { path in
                            switch snapshot.listDirectory(path: path) {
                            case .listed(let entries): return entries.map(\.name)
                            case .failed:
                                throw NSError(domain: NSCocoaErrorDomain,
                                              code: NSFileReadNoPermissionError)
                            }
                        }).scanDetailed()
                    }
                }
            },
            sessionKey: { manager.fileBrowserReadSnapshot().nativeReservation.map { String($0.generation) } }
        )
        access.makeFileSession = {
            let snapshot = manager.fileBrowserReadSnapshot()
            let writer = snapshot.engine as? any EagleVFSWriteAccess
            let files = EagleWalletCardFileAccess(
                vfsReady: { snapshot.isVFSReady },
                vfsRead: { snapshot.engine.readFile(path: $0, maxSize: $1) },
                vfsWrite: { target, data in
                    guard let writer else { return false }
                    let temporary = FileManager.default.temporaryDirectory
                        .appendingPathComponent("eagle-wallet-" + UUID().uuidString + ".bin")
                    do { try data.write(to: temporary, options: .atomic) } catch { return false }
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    return writer.overwriteFile(target: target, source: temporary.path) == 0
                },
                vfsFileSize: { snapshot.engine.fileSize(path: $0) }
            )
            return EagleWalletCardFileSession(files: files, reservation: snapshot.nativeReservation,
                                             requiresReservation: true)
        }
        let fence = EagleWalletCardReadinessFence()
        access.readinessFence = fence
        // @Published passes the new readiness value synchronously, before its
        // stored value changes. Revocation therefore does not wait for a UI
        // refresh, a providerIdentity getter or a queued publisher delivery.
        access.observations.append(manager.$sbxready.sink { ready in
            if !ready { fence.revoke() }
        })
        access.observations.append(manager.$vfsready.sink { ready in
            if !ready { fence.revoke() }
        })
        return access
    }
}
