#!/usr/bin/env python3
"""Verify real Wallet selection and one-operation contexts with synthetic files.

No app, carrier, native engine or real Wallet data runs. The provider's actual
selector, lease, file factory and captured-session closure are extracted; only
their existing transport/profile interfaces are replaced with local fixtures.
"""
from pathlib import Path
import argparse
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    cursor, depth = opening + 1, 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


COMMON = r'''
import Combine
import Foundation
nonisolated func require(_ value: Bool, _ message: String) {
    if !value { print("FAIL: " + message); exit(2) }
}
nonisolated final class Store: @unchecked Sendable {
    private let lock = NSLock()
    private var data: [String: Data] = [:]
    private var writes: [String] = []
    private var readCount = 0
    private var partial = false
    private var pausePath: String?
    let paused = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
    func seed(_ path: String, _ bytes: Data) { lock.lock(); data[path] = bytes; lock.unlock() }
    func bytes(_ path: String) -> Data? { lock.lock(); defer { lock.unlock() }; return data[path] }
    func read(_ path: String) -> Data? {
        lock.lock(); readCount += 1; let value = data[path]
        let pause = value != nil && pausePath == path
        if pause { pausePath = nil }; lock.unlock()
        if pause { paused.signal(); require(proceed.wait(timeout: .now() + 5) == .success, "Paused fixture resumed") }
        return value
    }
    func write(_ path: String, _ bytes: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }; writes.append(path)
        if partial { partial = false; data[path] = Data(bytes.prefix(2)); return false }
        data[path] = bytes; return true
    }
    func failNextWrite() { lock.lock(); partial = true; lock.unlock() }
    func pauseReadback(_ path: String) { lock.lock(); pausePath = path; lock.unlock() }
    func writesTo(_ path: String) -> Int { lock.lock(); defer { lock.unlock() }; return writes.filter { $0 == path }.count }
    var totalWrites: Int { lock.lock(); defer { lock.unlock() }; return writes.count }
    var reads: Int { lock.lock(); defer { lock.unlock() }; return readCount }
}
nonisolated final class NativeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 1
    private var active = 0, maximum = 0, begins = 0, ends = 0
    var current: UInt64 { lock.lock(); defer { lock.unlock() }; return generation }
    func advance() { lock.lock(); generation += 1; lock.unlock() }
    func begin(_ expected: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }; guard expected == generation else { return false }
        active += 1; begins += 1; maximum = max(maximum, active); return true
    }
    func end() { lock.lock(); active -= 1; ends += 1; lock.unlock() }
    func balanced() -> Bool { lock.lock(); defer { lock.unlock() }; return active == 0 && begins == ends && maximum <= 1 }
}
nonisolated final class FileEngine: EagleVFSReadAccess, EagleVFSWriteAccess, @unchecked Sendable {
    let store = Store(), gate = NativeGate()
    func listDirectory(path: String) -> EagleVFSListResult {
        let root = "/var/mobile/Library/Passes/Cards"
        let path = path.hasPrefix("/private/var/") ? String(path.dropFirst(8)) : path
        if path == root { return .listed([.init(name: "Synthetic.pkpass", isDirectory: true)]) }
        if path == root + "/Synthetic.pkpass" { return .listed([.init(name: "cardBackground@2x.png", isDirectory: false)]) }
        return .failed(-1)
    }
    func readFile(path: String, maxSize: Int) -> Data? { store.read(path) }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { nil }
    func fileSize(path: String) -> Int64 { Int64(store.bytes(path)?.count ?? -1) }
    func writeFile(path: String, data: Data) -> Bool { preconditionFailure("Preserve overwriteFile(target:source:) semantics") }
    func overwriteFile(target: String, source: String) -> Int32 {
        guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: source)) else { return -1 }
        return store.write(target, bytes) ? 0 : -1
    }
    func zeroFile(path: String, entireFile: Bool) -> Int32 { -1 }
}
@MainActor final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    @Published var vfsready = false
    var engine = FileEngine()
    var restarts = 0
    func respring() { restarts += 1 }
    func vfsread(path: String, maxSize: Int) -> Data? { vfsready ? engine.readFile(path: path, maxSize: maxSize) : nil }
    func vfssize(path: String) -> Int64 { vfsready ? engine.fileSize(path: path) : -1 }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool { vfsready && engine.store.write(target, data) }
    func fileBrowserReadSnapshot() -> EagleFileBrowserReadSnapshot {
        let engine = engine
        return .init(engine: engine, isVFSReady: vfsready,
                     nativeReservation: .init(generation: engine.gate.current,
                                              begin: { engine.gate.begin($0) }, end: { engine.gate.end() }))
    }
}
struct EagleAccessContext { let version: OperatingSystemVersion; let machine: String; let systemBuild: String? }
enum Scope { case fullPrepare, kernelStageOnly }
struct Route { let scope: Scope }
@MainActor enum EagleAccessComposition {
    static var metadataReady = false
    static var scope = Scope.fullPrepare
    static func select(for context: EagleAccessContext) -> Route? { metadataReady ? .init(scope: scope) : nil }
}
@MainActor enum EaglePrepareEngineRegistry {
    static func make(for route: Route) -> Bool? { true }
}
nonisolated func devicemachine() -> String { "synthetic-device" }
nonisolated func eagleSystemBuild() -> String? { "synthetic-build" }
nonisolated final class EagleHotd0gTransport: @unchecked Sendable {
    struct Identity { let device: UInt64; let inode: UInt64 }
    enum Failure: Error { case stale, missing, partial }
    static let shared = EagleHotd0gTransport()
    private let lock = NSLock()
    private var carrier = false, currentGeneration: UInt64 = 1
    private var stores: [UInt64: Store] = [1: Store()]
    private var operations: [(UInt64, String)] = []
    var generation: UInt64 { lock.lock(); defer { lock.unlock() }; return currentGeneration }
    var hasCarrier: Bool { lock.lock(); defer { lock.unlock() }; return carrier }
    func enable() { lock.lock(); carrier = true; lock.unlock() }
    func advance() { lock.lock(); currentGeneration += 1; stores[currentGeneration] = Store(); lock.unlock() }
    func store(_ generation: UInt64) -> Store { lock.lock(); defer { lock.unlock() }; return stores[generation]! }
    private func admitted(_ expected: UInt64, _ action: String) throws -> Store {
        lock.lock(); defer { lock.unlock() }
        guard carrier, currentGeneration == expected else { throw Failure.stale }
        operations.append((expected, action)); return stores[expected]!
    }
    func recordBackup(_ generation: UInt64) throws { _ = try admitted(generation, "backup") }
    func fileIdentity(path: String, expectedGeneration: UInt64) throws -> Identity {
        let store = try admitted(expectedGeneration, "identity")
        guard store.bytes(path) != nil else { throw Failure.missing }
        return .init(device: expectedGeneration, inode: UInt64(bitPattern: Int64(path.hashValue)))
    }
    func readExact(path: String, maxBytes: Int, expectedGeneration: UInt64,
                   allowEmpty: Bool = false, expectedIdentity: Identity? = nil) throws -> Data {
        let store = try admitted(expectedGeneration, "read")
        guard let bytes = store.read(path), bytes.count <= maxBytes,
              allowEmpty || !bytes.isEmpty else { throw Failure.missing }
        if let expectedIdentity {
            let identity = try fileIdentity(path: path, expectedGeneration: expectedGeneration)
            guard identity.device == expectedIdentity.device && identity.inode == expectedIdentity.inode else { throw Failure.stale }
        }
        return bytes
    }
    func overwriteExisting(path: String, data: Data, maxBytes: Int, expectedGeneration: UInt64,
                           allowEmptyTarget: Bool = false, expectedIdentity: Identity? = nil) throws {
        let store = try admitted(expectedGeneration, "write")
        guard data.count <= maxBytes else { throw Failure.missing }
        if let expectedIdentity {
            let identity = try fileIdentity(path: path, expectedGeneration: expectedGeneration)
            guard identity.device == expectedIdentity.device && identity.inode == expectedIdentity.inode else { throw Failure.stale }
        }
        guard store.write(path, data) else { throw Failure.partial }
    }
    func canOverwriteExisting(path: String, maxBytes: Int, expectedGeneration: UInt64) throws -> Bool {
        let store = try admitted(expectedGeneration, "probe"); return store.bytes(path) != nil
    }
    func operationCount(_ generation: UInt64) -> Int {
        lock.lock(); defer { lock.unlock() }; return operations.filter { $0.0 == generation }.count
    }
}
LEASE_SOURCE
nonisolated enum EagleHotd0gWalletCardProvider {
    static let maximumArtworkBytes = 16 * 1024 * 1024
    static let lease = EagleHotd0gWalletCardLease()
    @MainActor static var lastAccess: EagleWalletCardAccess?
    static func walletLimit(_ path: String, writing: Bool) -> Int? { maximumArtworkBytes }
    static func read(path: String, maximumSize: Int, transport: EagleHotd0gTransport, generation: UInt64) -> Data? {
        try? transport.readExact(path: path, maxBytes: maximumSize, expectedGeneration: generation)
    }
    static func write(path: String, data: Data, transport: EagleHotd0gTransport, generation: UInt64) -> Bool {
        do { try transport.overwriteExisting(path: path, data: data, maxBytes: maximumArtworkBytes, expectedGeneration: generation); return true } catch { return false }
    }
    static func size(path: String, transport: EagleHotd0gTransport, generation: UInt64) -> Int64 {
        (try? transport.readExact(path: path, maxBytes: maximumArtworkBytes, expectedGeneration: generation)).map { Int64($0.count) } ?? -1
    }
    static func backupPath(for target: String, transport: EagleHotd0gTransport, generation: UInt64) -> String {
        guard (try? transport.recordBackup(generation)) != nil else { return "/invalid-backup" }
        return target + ".alternative.backup"
    }
    FILE_FACTORY
    @MainActor static func make() -> EagleWalletCardAccess {
        let transport = EagleHotd0gTransport.shared
        let lease = lease
        let access = EagleWalletCardAccess(
            objectWillChange: ObservableObjectPublisher(),
            files: fileAccess(transport: transport, lease: lease),
            discoveryReadiness: { lease.admits(transport) },
            mutationReadiness: { lease.admits(transport) }, restartInterface: {},
            providerIdentifier: "hotd0g-card",
            backupLocation: { target in backupPath(for: target, transport: transport, generation: transport.generation) },
            scanCards: { .init(cards: [], status: .emptyVerified) }
            SESSION_ARGUMENT
        )
        lastAccess = access; return access
    }
    SELECTOR
    ROUTE_METHOD
}
@MainActor func eagleWalletCardLiveAccess() -> EagleWalletCardAccess { EagleHotd0gWalletCardProvider.selectLive() }
GATE_SOURCE
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
'''

COLD = r'''
@MainActor func coldStart() {
    let firstScene = EagleWalletCardAccess.live
    let secondScene = EagleWalletCardAccess.live
    require(firstScene === secondScene && firstScene.providerIdentifier == "hotd0g-card", "Both scenes capture one live observable facade while metadata is cold")
    let oldIdentity = firstScene.providerIdentity
    EagleAccessComposition.metadataReady = true
    EagleAccessManager.shared.sbxready = true
    EagleAccessManager.shared.vfsready = true
    require(firstScene.providerIdentifier == "darksword" && firstScene.canDiscover && firstScene.canMutate,
            "cold .live must resolve the validated prepared provider after metadata/Prepare become ready")
    require(firstScene === secondScene && firstScene.providerIdentity != oldIdentity,
            "Existing scenes keep their facade and invalidate prior provider identity")
    require(firstScene.scanCards().status == .found, "Prepared discovery still uses the existing metadata snapshot fallback")
    var updates = 0
    let observation = firstScene.objectWillChange.sink { updates += 1 }
    EagleAccessManager.shared.sbxready = false
    let deadline = Date().addingTimeInterval(1)
    while updates == 0 && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
    require(updates > 0, "Existing scenes receive the manager readiness publisher through the same facade")
    let transport = EagleHotd0gTransport.shared
    transport.enable(); EagleHotd0gWalletCardProvider.lease.set(transport.generation)
    EagleHotd0gWalletCardProvider.lastAccess?.invalidateProviderSession()
    require(firstScene.providerIdentifier == "hotd0g-card" && firstScene.canMutate,
            "A verified alternative remains usable while Prepare is not ready")
    EagleAccessManager.shared.sbxready = true
    EagleAccessComposition.scope = .kernelStageOnly
    require(firstScene.providerIdentifier == "hotd0g-card", "A kernel-only route cannot grant prepared Wallet files")
    EagleAccessComposition.scope = .fullPrepare
    require(firstScene.providerIdentifier == "darksword" && !firstScene.admitsMutation(oldIdentity),
            "Validated full Prepare renews the selected identity, without accepting a stale picker")
    withExtendedLifetime(observation) {}
    print("PASS: cold metadata→validated Prepare resolves existing live instance in both scenes, renews identity and discovers supported metadata")
}
'''

CONTEXT = r'''
nonisolated final class ResultBox: @unchecked Sendable {
    private let lock = NSLock(); private var _done = false
    func finish() { lock.lock(); _done = true; lock.unlock() }
    var done: Bool { lock.lock(); defer { lock.unlock() }; return _done }
}
@MainActor func contexts(_ root: URL) throws {
    let transport = EagleHotd0gTransport.shared
    transport.enable(); EagleHotd0gWalletCardProvider.lease.set(transport.generation)
    let alternate = EagleHotd0gWalletCardProvider.make()
    let manager = EagleAccessManager(); manager.sbxready = true; manager.vfsready = true
    let prepared = EagleWalletCardAccess.legacy(manager: manager)
    var choosePrepared = false
    let router = EagleWalletCardAccess.routing(prepared: prepared, alternative: alternate,
                                              prefersPrepared: { choosePrepared })
    let target = root.appendingPathComponent("unavailable-parent/card.png").path
    let original = Data([137,80,78,71,13,10,26,10,1]), desired = Data([137,80,78,71,13,10,26,10,2])
    let gen = transport.generation, store = transport.store(gen)
    store.seed(target, original); manager.engine.store.seed(target, Data([9,9,9]))
    let identity = router.providerIdentity
    let scan = router.captureContext()!
    require(!scan.files.writePreferLocal(path: target, data: desired), "Inventory context never permits mutations")
    scan.finish(); require(!scan.isCurrent && scan.scanCards().status == .unreadable, "Finished scan is revoked")

    let pending = router.captureContext(expected: identity, mutationTargets: [target])!
    require(pending.files.readCompletePreferLocal(path: target, maximumSize: 100) == original, "Read starts on the captured alternative")
    choosePrepared = true; router.refreshProviderSelection()
    require(!pending.isCurrent && !pending.files.writePreferLocal(path: target, data: desired) && store.bytes(target) == original,
            "Selection changed after read but before target write: abort stale and keep original")
    require(manager.engine.store.totalWrites == 0, "Old context never redirects to the new provider")
    pending.finish()

    choosePrepared = false; router.refreshProviderSelection()
    let recovering = router.captureContext(expected: router.providerIdentity, mutationTargets: [target])!
    store.failNextWrite()
    var firstWrite = true
    let outcome = EagleVerifiedFileTransaction.run(previous: original, desired: desired, write: { bytes in
        let accepted = recovering.files.writePreferLocal(path: target, data: bytes)
        if firstWrite { firstWrite = false; choosePrepared = true; router.refreshProviderSelection() }
        return accepted
    }, read: { recovering.files.readCompletePreferLocal(path: target, maximumSize: 100) })
    require(outcome == .recovered && store.bytes(target) == original && manager.engine.store.totalWrites == 0,
            "A partial write reads back and rolls back through the original delegate after selection changes")
    recovering.finish()
    let writesAfterFinish = store.totalWrites
    require(!recovering.files.writePreferLocal(path: target, data: desired) && store.totalWrites == writesAfterFinish,
            "A caller cannot reuse a finished mutation context for a second action")

    choosePrepared = false; router.refreshProviderSelection()
    let pinned = router.captureContext(expected: router.providerIdentity, mutationTargets: [target])!
    require(pinned.files.writePreferLocal(path: target, data: desired), "First target write uses captured carrier A")
    transport.advance(); let next = transport.generation; transport.store(next).seed(target, original)
    EagleHotd0gWalletCardProvider.lease.set(next); alternate.invalidateProviderSession()
    let beforeB = transport.operationCount(next)
    require(!pinned.isCurrent && pinned.files.readCompletePreferLocal(path: target, maximumSize: 100) == nil &&
            !pinned.files.writePreferLocal(path: target, data: original) &&
            pinned.backupPath(for: target).contains("expired") && pinned.canOverwriteArtwork?(target) != true,
            "Carrier A→B cannot renew files, backup resolver or probe, even after target mutation began")
    require(transport.operationCount(next) == beforeB && transport.store(next).bytes(target) == original,
            "Stale context touches no B operations or B original")
    pinned.finish()
    let fresh = router.captureContext(expected: router.providerIdentity, mutationTargets: [target])!
    require(fresh.files.readCompletePreferLocal(path: target, maximumSize: 100) == original,
            "A new operation captures the renewed carrier B")
    fresh.finish()

    choosePrepared = true; router.refreshProviderSelection()
    let native = router.captureContext(expected: router.providerIdentity, mutationTargets: [target])!
    require(native.files.readCompletePreferLocal(path: target, maximumSize: 100) == Data([9,9,9]), "Prepared context uses captured file engine")
    require(native.files.writePreferLocal(path: target, data: desired) && manager.engine.store.bytes(target) == desired,
            "Prepared writes preserve existing temporary-source overwrite semantics")
    require(manager.engine.gate.balanced(), "Nested file callbacks hold one balanced native reservation, without overlap")
    let oldEngine = manager.engine
    oldEngine.gate.advance(); manager.engine = FileEngine(); manager.engine.store.seed(target, original)
    require(!native.files.writePreferLocal(path: target, data: desired) && manager.engine.store.totalWrites == 0,
            "An obsolete captured native generation cannot write through a replacement engine")
    native.finish()

    let readinessTarget = target + ".readiness"
    manager.engine.store.seed(readinessTarget, original)
    let readiness = router.captureContext(expected: router.providerIdentity, mutationTargets: [readinessTarget])!
    manager.sbxready = false
    require(!readiness.isCurrent && !readiness.files.writePreferLocal(path: readinessTarget, data: desired) &&
            manager.engine.store.bytes(readinessTarget) == original,
            "Readiness publisher revokes a pending write synchronously, without identity getter or UI handoff")
    readiness.finish(); manager.sbxready = true

    let local = root.appendingPathComponent("local-card.png"); try original.write(to: local)
    let localContext = router.captureContext(expected: router.providerIdentity, mutationTargets: [local.path])!
    choosePrepared = false; router.refreshProviderSelection()
    let localWrite = localContext.files.writePreferLocal(path: local.path, data: desired)
    let localAfter = try Data(contentsOf: local)
    require(!localWrite && localAfter == original,
            "Session guard also precedes a successful local-first atomic write")
    localContext.finish()
    print("PASS: immutable provider/backup/file contexts, stale-before-write rejection, same-provider rollback, carrier/native generation pins and finish revocation")

    // Real worker + first-copy backup paused during readback, before any target
    // write. Another scene's operation stays excluded by the real shared gate.
    let current = transport.generation, activeStore = transport.store(current)
    activeStore.seed(target, original)
    let context = router.captureContext(expected: router.providerIdentity, mutationTargets: [target])!
    let backupPath = context.backupPath(for: target)
    activeStore.pauseReadback(backupPath)
    let suite = "wallet-context-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let service = EagleWalletCardBackupService(files: context.files, defaults: defaults,
                    receiptRoot: root.appendingPathComponent("receipts"), protectedBackupRoot: root.appendingPathComponent("private"))
    let worker = EagleHotd0gWalletCardWorker(files: context.files, artworkPath: target,
                    artworkBackup: backupPath, documentPath: target + ".json", documentBackup: target + ".json.backup", backup: service)
    let token = EagleWalletCardOperationGate.shared.begin()!
    let completed = ResultBox()
    DispatchQueue.global().async { _ = worker.applyArtwork(desired); completed.finish() }
    require(activeStore.paused.wait(timeout: .now() + 5) == .success, "Worker paused after preserving its original backup")
    require(EagleWalletCardOperationGate.shared.begin() == nil, "Another scene cannot overlap a suspended Wallet mutation")
    let writesBefore = activeStore.writesTo(target)
    choosePrepared = true; router.refreshProviderSelection(); activeStore.proceed.signal()
    let deadline = Date().addingTimeInterval(5)
    while !completed.done && Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
    require(completed.done && activeStore.writesTo(target) == writesBefore && activeStore.bytes(target) == original,
            "Provider change during real backup/readback aborts before target write and preserves original")
    require(activeStore.bytes(backupPath) == original, "The preserved first-copy backup belongs to the original provider")
    context.finish(); EagleWalletCardOperationGate.shared.end(token)
    let nextToken = EagleWalletCardOperationGate.shared.begin()
    require(nextToken != nil, "Only completion releases the shared action gate")
    if let nextToken { EagleWalletCardOperationGate.shared.end(nextToken) }
    print("PASS: real worker/backup suspended across scenes, first-copy preserved, provider changed before write, shared gate held until completion")

    manager.sbxready = true; manager.vfsready = true
    let nativeTarget = target + ".native-handoff"
    let nativeStore = manager.engine.store
    nativeStore.seed(nativeTarget, original)
    let handoff = router.captureContext(expected: router.providerIdentity, mutationTargets: [nativeTarget])!
    let nativeBackup = handoff.backupPath(for: nativeTarget)
    nativeStore.pauseReadback(nativeBackup)
    let nativeService = EagleWalletCardBackupService(files: handoff.files, defaults: defaults,
                    receiptRoot: root.appendingPathComponent("native-receipts"), protectedBackupRoot: root.appendingPathComponent("native-private"))
    let nativeWorker = EagleHotd0gWalletCardWorker(files: handoff.files, artworkPath: nativeTarget,
                    artworkBackup: nativeBackup, documentPath: nativeTarget + ".json", documentBackup: nativeTarget + ".json.backup", backup: nativeService)
    let nativeToken = EagleWalletCardOperationGate.shared.begin()!
    let nativeCompleted = ResultBox()
    DispatchQueue.global().async { _ = nativeWorker.applyArtwork(desired); nativeCompleted.finish() }
    require(nativeStore.paused.wait(timeout: .now() + 5) == .success, "Prepared worker reaches backup readback")
    // Do not consult providerIdentity or deliver queued MainActor observers.
    // The @Published value sink itself must revoke the captured prewrite epoch.
    manager.sbxready = false
    require(!handoff.isCurrent, "Published readiness revokes the suspended context immediately")
    nativeStore.proceed.signal()
    let nativeDeadline = Date().addingTimeInterval(5)
    while !nativeCompleted.done && Date() < nativeDeadline { Thread.sleep(forTimeInterval: 0.002) }
    require(nativeCompleted.done && nativeStore.writesTo(nativeTarget) == 0 &&
            nativeStore.bytes(nativeTarget) == original && nativeStore.bytes(nativeBackup) == original,
            "Real prepared backup→write handoff aborts without a UI/identity refresh and keeps both original and backup")
    handoff.finish(); EagleWalletCardOperationGate.shared.end(nativeToken)
    require(manager.engine.gate.balanced(), "Native reservation remains balanced across readiness loss")
    print("PASS: synchronous readiness fence during real suspended backup/readback; no providerIdentity getter, native generation unchanged, zero target writes")
}
'''


def build_fixture(source_root, output, baseline=False):
    provider = (source_root/'EagleSources/EagleServices/Wallet/EagleHotd0gWalletCardProvider.swift').read_text()
    current = (ROOT/'EagleSources/EagleServices/Wallet/EagleHotd0gWalletCardProvider.swift').read_text()
    lease = declaration(current, 'nonisolated final class EagleHotd0gWalletCardLease:')
    factory = declaration(current, '    private nonisolated static func fileAccess(')
    selector = declaration(provider, '    @MainActor\n    static func selectLive()')
    route = declaration(provider, '    @MainActor\n    private static func hasPreparedRoute()') if 'private static func hasPreparedRoute()' in provider else ''
    session = ''
    if not baseline:
        marker = '            makeFileSession: '
        start = current.index(marker) + len(marker)
        session = ', makeFileSession: ' + declaration(current, marker)[len(marker):]
    safety = (ROOT/'EagleSources/EagleServices/Wallet/EagleWalletCardSafety.swift').read_text()
    gate = declaration(safety, '@MainActor\nfinal class EagleWalletCardOperationGate')
    common = COMMON.replace('LEASE_SOURCE', lease).replace('FILE_FACTORY', factory).replace('SELECTOR', selector).replace('ROUTE_METHOD', route).replace('SESSION_ARGUMENT', session).replace('GATE_SOURCE', gate)
    tests = COLD + ('' if baseline else CONTEXT)
    tests += '\n@main struct Tests { @MainActor static func main() throws { coldStart(); '
    if not baseline: tests += 'try contexts(URL(fileURLWithPath: CommandLine.arguments[1])); '
    tests += 'print("PASS: Wallet provider routing regression suite"); } }\n'
    source = output/('Before.swift' if baseline else 'After.swift'); source.write_text(common+tests)
    binary = output/('before' if baseline else 'after')
    relative = [
        'EagleCore/Networking/EagleBoundedDownloadedData.swift',
        'EagleCore/Access/EagleVFSReadAccess.swift', 'EagleCore/Access/EagleVFSWriteAccess.swift',
        'EagleCore/Files/EagleFileBrowserReadReservation.swift',
        'EagleServices/Files/EagleFileBrowserReadWorker.swift',
        'EagleServices/Wallet/EagleWalletCardDiscovery.swift',
        'EagleServices/Wallet/EagleWalletCardFileAccess.swift',
        'EagleServices/Wallet/EagleWalletCardAccess.swift',
    ]
    sources = [source_root/'EagleSources'/name if (source_root/'EagleSources'/name).is_file() else ROOT/'EagleSources'/name for name in relative]
    if not baseline:
        sources += [ROOT/'EagleSources'/name for name in ['EagleServices/Wallet/EagleWalletCardBackupService.swift', 'EagleServices/Wallet/EagleWalletPassDocument.swift', 'EagleServices/Files/EagleVerifiedFileTransaction.swift', 'EagleServices/Wallet/EagleHotd0gWalletCardWorker.swift']]
    subprocess.run(['xcrun','swiftc','-swift-version','5','-default-isolation','MainActor','-strict-concurrency=complete','-warnings-as-errors','-parse-as-library',*map(str,sources),str(source),'-o',str(binary)],check=True)
    result = subprocess.run([str(binary),str(output)],capture_output=True,text=True,timeout=30)
    (output/('before.log' if baseline else 'after.log')).write_text(result.stdout+result.stderr)
    print(result.stdout+result.stderr)
    if baseline:
        assert result.returncode==2 and 'cold .live must resolve' in result.stdout, 'Baseline must reproduce the cold-provider defect'
    else:
        assert result.returncode==0 and 'PASS: Wallet provider routing regression suite' in result.stdout


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline-root',type=Path)
    parser.add_argument('--output',type=Path,default=ROOT/'build/wallet-provider-routing/tests')
    args=parser.parse_args();args.output.mkdir(parents=True,exist_ok=True)
    if args.baseline_root: build_fixture(args.baseline_root,args.output,baseline=True)
    build_fixture(ROOT,args.output)


if __name__=='__main__': main()
