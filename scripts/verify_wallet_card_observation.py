#!/usr/bin/env python3
"""Verify Wallet readiness observation and explicit respring through Eagle."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency

root = Path(__file__).resolve().parents[1]
current = (root / app_source_path("views/tweaks/CardView.swift")).read_text()
assert "@ObservedObject private var access = EagleWalletCardAccess.live" in current
assert "activeMutationContext?.files ?? cardsContext?.files ?? access.files" in current
# Prepare takes the place of the main button in the gallery that Card shows.
gallery = (root / app_source_path("views/tweaks/CardThemeGalleryView.swift")).read_text()
bar = (root / app_source_path("views/new/EagleScreenBackdrop.swift")).read_text().split("struct EagleApplyBar", 1)[1]
assert "CardThemeGalleryView(" in current
assert 'EagleApplyBar(ready: access.canMutate || access.providerIdentifier != "darksword")' in gallery
assert "EagleAccessView(compact: true" in bar.split("\n}\n", 1)[0]
assert current.count("access.respring()") == 1
assert ".onChange(of: access.canDiscover)" in current
assert ".onChange(of: access.canMutate)" in current
assert ".onChange(of: access.providerIdentity)" in current
assert "guard !working, access.canDiscover else { return }" in current
assert "selected: card, current: cards, sandboxReady: access.canMutate" in current
assert "guard let context = access.captureContext() else { return }" in current
assert "let scanCards = context.scanCards" in current
assert "let files = context.files" in current
assert "self.access.admitsDiscovery(providerIdentity)" in current
assert "access.admitsMutation(imageProviderIdentity)" in current
assert "access.admitsMutation(cardsProviderIdentity)" in current
assert "self.artworkProbeRequestID == requestID" in current
assert "self.artworkProbeCardID == card.id" in current
assert "self.artworkProbePath == card.imgpath" in current
assert "self.access.admitsMutation(providerIdentity)" in current
assert "self.cardsProviderIdentity == providerIdentity" in current
assert "cancelArtworkProbe()" in current.split("private func invalidateCardContext()", 1)[1]
assert "canApplyArtworkCard(card)" in current.split("private func applyreplace(", 1)[1]
import_result = current.split(".onChange(of: pickedImage?.id)", 1)[1].split(".onAppear {", 1)[0]
assert "if artworkApplyReady(for: card)" in import_result
assert "beginArtworkProbe(for: card, action: .applyImage(card, data))" in import_result
assert "status = EagleLocalization.text(" in import_result.split(
    "guard access.admitsMutation(imageProviderIdentity)", 1
)[1].split("let admission", 1)[0]
provider = (root / app_source_path("EagleServices/Wallet/EagleHotd0gWalletCardProvider.swift")).read_text()
selected_probe = provider.split("canOverwriteArtwork: { path in", 1)[1].split("scanCards: {", 1)[0]
assert "lease.expectedGeneration(for: transport)" in selected_probe
assert "walletLimit(path, writing: true)" in selected_probe
assert "limit == maximumArtworkBytes" in selected_probe
assert "transport.canOverwriteExisting(" in selected_probe
assert "lease.admits(transport)" in selected_probe
require_no_manager_dependency(current)
assert "mgr." not in current
print("PASS: Wallet readiness observation and explicit-only respring", flush=True)

swift = r'''
import Combine
import Foundation
nonisolated final class DirectoryFixture: EagleVFSReadAccess, @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 1
    private var active = 0
    private var begins = 0
    private var ends = 0
    private var overlaps = 0
    private var listings = 0
    private var contentReads = 0
    func currentGeneration() -> UInt64 {
        lock.lock(); defer { lock.unlock() }; return generation
    }
    func replaceSession() {
        lock.lock(); defer { lock.unlock() }; generation += 1
    }
    func begin(_ expected: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard generation == expected else { return false }
        begins += 1
        active += 1
        if active > 1 { overlaps += 1 }
        return true
    }
    func end() {
        lock.lock(); defer { lock.unlock() }
        active -= 1; ends += 1
    }
    func counts() -> (Int, Int, Int, Int, Int, Int) {
        lock.lock(); defer { lock.unlock() }
        return (active, begins, ends, overlaps, listings, contentReads)
    }
    func listDirectory(path: String) -> EagleVFSListResult {
        lock.lock(); listings += 1; lock.unlock()
        Thread.sleep(forTimeInterval: 0.001)
        let root = "/var/mobile/Library/Passes/Cards"
        let canonical = path.hasPrefix("/private/var/") ? String(path.dropFirst(8)) : path
        if canonical == root {
            return .listed([.init(name: "SyntheticCard.pkpass", isDirectory: true)])
        }
        if canonical == root + "/SyntheticCard.pkpass" {
            return .listed([.init(name: "cardBackground@2x.png", isDirectory: false)])
        }
        return .failed(-1)
    }
    func readFile(path: String, maxSize: Int) -> Data? {
        lock.lock(); contentReads += 1; lock.unlock(); return nil
    }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        lock.lock(); contentReads += 1; lock.unlock(); return nil
    }
    func fileSize(path: String) -> Int64 {
        lock.lock(); contentReads += 1; lock.unlock(); return -1
    }
}
nonisolated final class ScanResults: @unchecked Sendable {
    private let lock = NSLock()
    private var found = 0
    func append(_ result: EagleWalletCardScanResult) {
        lock.lock(); defer { lock.unlock() }
        if result.status == .found && result.cards.count == 1 { found += 1 }
    }
    var foundCount: Int {
        lock.lock(); defer { lock.unlock() }; return found
    }
}
@MainActor final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    @Published var vfsready = false
    var restarts = 0
    var reads = 0
    var writes = 0
    let directoryFixture = DirectoryFixture()
    func fileBrowserReadSnapshot() -> EagleFileBrowserReadSnapshot {
        let engine = directoryFixture
        return EagleFileBrowserReadSnapshot(
            engine: engine, isVFSReady: vfsready,
            nativeReservation: .init(
                generation: engine.currentGeneration(),
                begin: { engine.begin($0) }, end: { engine.end() }
            )
        )
    }
    func respring() { restarts += 1 }
    func vfssize(path: String) -> Int64 { 1 }
    func vfsread(path: String, maxSize: Int) -> Data? {
        reads += 1
        return Data([7])
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes += 1
        return true
    }
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@MainActor func eagleWalletCardLiveAccess() -> EagleWalletCardAccess {
    .legacy(manager: EagleAccessManager.shared)
}
@main struct Tests {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleWalletCardAccess.legacy(manager: manager)
        require(!access.canDiscover && !access.canMutate && !access.sandboxReady &&
                manager.restarts == 0 && manager.reads == 0 && manager.writes == 0,
                "Construction has no native operation")
        require(access.objectWillChange === manager.objectWillChange,
                "Eagle access forwards the exact existing observation publisher")
        require(access.files.readVFS(path: "/card", maximumSize: 10) == nil && manager.reads == 0,
                "Unavailable VFS is not called")
        manager.sbxready = true
        require(access.canDiscover && access.canMutate && access.sandboxReady && manager.restarts == 0,
                "Legacy Prepare grants both Wallet capabilities without restarting")
        manager.sbxready = false
        require(!access.canDiscover && !access.canMutate && !access.sandboxReady,
                "Legacy readiness can fall for both Wallet capabilities")
        var inventoryReady = true
        var editingReady = false
        let readOnly = EagleWalletCardAccess(
            objectWillChange: other.objectWillChange,
            files: .legacy(manager: other),
            discoveryReadiness: { inventoryReady },
            mutationReadiness: { editingReady },
            restartInterface: { other.respring() },
            providerIdentifier: "fixture",
            scanCards: { EagleWalletCardScanResult(cards: [], status: .emptyVerified) }
        )
        require(readOnly.canDiscover && !readOnly.canMutate && !readOnly.sandboxReady,
                "Inventory access must not enable Wallet mutations")
        inventoryReady = false
        editingReady = true
        require(!readOnly.canDiscover && !readOnly.canMutate && !readOnly.sandboxReady,
                "A write-only transport cannot mutate a card it cannot discover")
        inventoryReady = true
        require(readOnly.canDiscover && readOnly.canMutate && readOnly.sandboxReady,
                "Mutation becomes available only when discovery and editing are both ready")
        require(readOnly.scanCards().status == .emptyVerified,
                "Inventory uses the reader bound to this provider")
        let before = readOnly.providerIdentity
        let pendingScan = readOnly.scanCards()
        let pendingPicker = before
        require(readOnly.admitsDiscovery(before) && readOnly.admitsMutation(before),
                "The current provider session admits its scan and pending picker")
        readOnly.invalidateProviderSession()
        require(readOnly.providerIdentity.identifier == "fixture" &&
                readOnly.providerIdentity.generation != before.generation,
                "A new provider session invalidates in-flight work while preserving the provider name")
        require(readOnly.canDiscover && readOnly.canMutate,
                "Session identity must be independent of unchanged readiness flags")
        require(pendingScan.status == .emptyVerified &&
                !readOnly.admitsDiscovery(before),
                "A completed scan from the previous generation must be rejected")
        require(!readOnly.admitsMutation(pendingPicker),
                "A picker from the previous generation must not apply its image")
        require(readOnly.admitsDiscovery(readOnly.providerIdentity) &&
                readOnly.admitsMutation(readOnly.providerIdentity),
                "The renewed session admits only its own inventory and mutation")
        let mixedCards = EagleWalletCardAccess(
            objectWillChange: other.objectWillChange,
            files: .legacy(manager: other),
            discoveryReadiness: { true },
            mutationReadiness: { true },
            restartInterface: {},
            providerIdentifier: "fixture-mixed",
            canOverwriteArtwork: { path in path == "/cards/writable.png" }
        )
        require(mixedCards.canMutate &&
                mixedCards.canOverwriteArtwork?("/cards/writable.png") == true &&
                mixedCards.canOverwriteArtwork?("/cards/readonly.png") == false,
                "Global write readiness must not grant Apply to every Card artwork")
        require(access.canOverwriteArtwork == nil,
                "Legacy DarkSword keeps its existing readiness route")
        manager.vfsready = true
        let scan = access.scanCards
        let discovered = scan()
        require(discovered.status == .found && discovered.cards.count == 1 &&
                discovered.cards[0].bgfilename == "cardBackground@2x.png",
                "Legacy Wallet uses the existing directory snapshot for its supported schema")
        let staleScan = access.scanCards
        manager.directoryFixture.replaceSession()
        let beforeStale = manager.directoryFixture.counts()
        require(staleScan().status == .unreadable,
                "A scan captured from an old native generation fails closed")
        require(manager.directoryFixture.counts().4 == beforeStale.4,
                "A rejected generation cannot call the directory engine")
        require(access.scanCards().status == .found,
                "The next scan captures the new session rather than retaining a stale snapshot")
        manager.vfsready = false
        let unavailableScan = access.scanCards
        manager.vfsready = true
        require(unavailableScan().status == .unreadable && access.scanCards().status == .found,
                "Availability is captured per operation, including unavailable-to-ready transition")
        let scanA = access.scanCards
        let scanB = access.scanCards
        let group = DispatchGroup()
        let results = ScanResults()
        for next in [scanA, scanB] {
            group.enter()
            DispatchQueue.global().async {
                results.append(next())
                group.leave()
            }
        }
        require(group.wait(timeout: .now() + 5) == .success && results.foundCount == 2,
                "Concurrent callers finish through the existing serial directory worker")
        let directoryCounts = manager.directoryFixture.counts()
        require(directoryCounts.0 == 0 && directoryCounts.1 == directoryCounts.2 &&
                directoryCounts.3 == 0 && directoryCounts.5 == 0 && manager.writes == 0,
                "Directory reservations balance without overlap, content reads or writes")
        require(access.files.readVFS(path: "/card", maximumSize: 10) == Data([7]) && manager.reads == 1,
                "File access uses the supplied manager")
        require(manager.restarts == 0 && other.restarts == 0, "No automatic respring")
        access.respring()
        require(manager.restarts == 1 && other.restarts == 0, "Explicit respring uses supplied manager only")
        print("PASS: per-scan snapshot, stale rejection, balanced serial reservations, metadata-only fallback; provider identity and explicit-only respring")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-observation-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSWriteAccess.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardDiscovery.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
