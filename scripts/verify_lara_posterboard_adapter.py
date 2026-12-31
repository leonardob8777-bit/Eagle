#!/usr/bin/env python3
"""Typecheck the real PosterBoard composition/adapter with actor-safe host fakes.

No device container is opened: stale generation and lost readiness are rejected
before directory access. Other native implementations are stubs, never loaded.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
adapters = ROOT / "EagleSources/EagleAdapters/PosterBoard/EaglePosterBoardAdapters.swift"
legacy_marker = "nonisolated struct EagleDarkSwordPosterBoardAccess:"
prior = subprocess.check_output(["git", "show", "HEAD:EagleSources/EagleAdapters/PosterBoard/EaglePosterBoardAdapters.swift"], cwd=ROOT, text=True)
assert adapters.read_text().split(legacy_marker, 1)[1] == prior.split(legacy_marker, 1)[1], "Existing PosterBoard adapter bodies changed"
core = (ROOT / "EagleSources/EagleCore/PosterBoard/EagleLaraPosterBoardStore.swift").read_text()
assert "removeItem(" not in core and "importThroughEagleBridge(" not in core
assert "EagleKamuiBridge" not in core

HARNESS = r'''
import Foundation

nonisolated final class EaglePrepareDiagnosticBridge: @unchecked Sendable {
    static let shared = EaglePrepareDiagnosticBridge()
    func log(_ message: String) { _ = message }
}

@MainActor final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var preparedEngineIdentifier: String? = "lara"
    var dsready = true, hasOffsets = true, vfsready = true, sbxready = true
    var dsrunning = false, vfsrunning = false, sbxrunning = false, rcrunning = false
    var fileopinprogress = false, rcSafetyLocked = false
}
@MainActor enum EagleAccessComposition {
    static var route: EagleAccessRoute? = .init(engineID: "lara", scope: .fullPrepare)
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? { route }
}
nonisolated enum EaglePrepareEngineRegistry {
    static func make(for route: EagleAccessRoute) -> Bool? { route.scope == .fullPrepare ? true : nil }
}
nonisolated func devicemachine() -> String { "iPhone17,2" }
nonisolated func eagleSystemBuild() -> String? { "24B156" }
nonisolated enum EaglePosterBoardUUID {
    static let allowsInstallWithoutPreparing = false
    static let saved: String? = nil
    static func discoverAndSave() -> String? { nil }
}
nonisolated enum AnimatedWallpaperError: Error { case posterBoardUnavailable, installationFailed }
nonisolated enum EagleWallpaperError: Error { case experimentalRestorePaused }
nonisolated enum PosterBoardWriter {
    static func install(descriptor: URL, extensionIdentifier: String, preserveDescriptorName: Bool) throws -> PosterBoardInstallResult {
        PosterBoardInstallResult(destination: URL(fileURLWithPath: "/unused"), wasCreated: true)
    }
}
nonisolated enum EagleKamuiBridge {
    static func latestInstalledAdapterIdentifier() -> String? { "kamui" }
    static func hasUsableAppGroup() -> Bool { false }
    static func diagnosticSnapshot() -> [String: Any] { [:] }
    static func verifyAccess() throws -> [String: Any] { [:] }
    static func verifyWorseQueryAccess() throws -> [String: Any] { [:] }
    static func installDescriptor(_ descriptor: URL, provider: String) throws -> String { "/unused" }
    static func installWorseQueryDescriptor(_ descriptor: URL, provider: String) throws -> String { "/unused" }
    static func restoreDescriptor(atPath: String) throws -> Bool { false }
    static func restoreWorseQueryDescriptor(atPath: String) throws -> Bool { false }
    static func latestInstalledDescriptorPath() -> String? { nil }
}
nonisolated final class NativeGate: @unchecked Sendable {
    static let shared = NativeGate()
    private let lock = NSLock()
    private var generation: UInt64 = 7
    private var profile = true
    private var vfs = true
    private var entered = 0
    private var ended = 0
    func set(generation: UInt64 = 7, profile: Bool = true, vfs: Bool = true) {
        lock.lock(); self.generation = generation; self.profile = profile; self.vfs = vfs; lock.unlock()
    }
    func snapshot(_ pointer: UnsafeMutablePointer<UInt64>) -> Bool {
        lock.lock(); defer { lock.unlock() }; pointer.pointee = generation; return true
    }
    func begin(_ value: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }; guard value == generation else { return false }; entered += 1; return true
    }
    func end() { lock.lock(); ended += 1; lock.unlock() }
    func profileReady() -> Bool { lock.lock(); defer { lock.unlock() }; return profile }
    func vfsReady() -> Bool { lock.lock(); defer { lock.unlock() }; return vfs }
    func balanced() -> Bool { lock.lock(); defer { lock.unlock() }; return entered == ended }
}
nonisolated func eagle_rc_lease_snapshot_generation(_ value: UnsafeMutablePointer<UInt64>) -> Bool { NativeGate.shared.snapshot(value) }
nonisolated func eagle_rc_lease_begin_operation_if_generation(_ value: UInt64) -> Bool { NativeGate.shared.begin(value) }
nonisolated func eagle_rc_lease_end_operation() { NativeGate.shared.end() }
nonisolated func lk_access_profile_ready() -> Bool { NativeGate.shared.profileReady() }
nonisolated func lk_access_vfs_isready() -> Bool { NativeGate.shared.vfsReady() }

@main struct Check {
    @MainActor static func main() async {
        let manager = EagleAccessManager.shared
        let selected = EaglePosterBoardAccesses.selected
        precondition(selected.identifier == "lara" && selected.canAttemptAccess)
        precondition(EaglePosterBoardAccesses.usesLaraRoute)
        precondition(EaglePosterBoardExperimentPolicy.mutationPaused(for: "kamui") &&
                     EaglePosterBoardExperimentPolicy.mutationPaused(for: "worse_query"))
        manager.sbxready = false
        precondition(!EaglePosterBoardAccesses.selected.canAttemptAccess, "incomplete sandbox cannot offer install")
        manager.sbxready = true; manager.hasOffsets = false
        precondition(!EaglePosterBoardAccesses.selected.canAttemptAccess, "missing applied compatibility cannot offer install")
        manager.hasOffsets = true; manager.vfsready = false
        precondition(!EaglePosterBoardAccesses.selected.canAttemptAccess, "incomplete VFS cannot offer install")
        manager.vfsready = true; manager.preparedEngineIdentifier = "darksword"
        precondition(EaglePosterBoardAccesses.selected.identifier == "lara" && !EaglePosterBoardAccesses.selected.canAttemptAccess,
                     "foreign ready flags do not borrow the Lara transport")
        manager.preparedEngineIdentifier = "lara"; manager.fileopinprogress = true
        precondition(!EaglePosterBoardAccesses.selected.canAttemptAccess, "busy app operation cannot capture wallpaper transport")
        manager.fileopinprogress = false
        let captured = EaglePosterBoardAccesses.selected
        NativeGate.shared.set(generation: 8)
        let staleRejected = await Task.detached {
            do { _ = try captured.verifyAccess(); return false } catch { return true }
        }.value
        precondition(staleRejected, "worker rejects replaced native generation before file access")
        NativeGate.shared.set(generation: 7, profile: false)
        let profileRejected = await Task.detached {
            do { _ = try captured.verifyAccess(); return false } catch { return true }
        }.value
        precondition(profileRejected, "worker rechecks applied profile before file access")
        NativeGate.shared.set(generation: 7, profile: true, vfs: false)
        let vfsRejected = await Task.detached {
            do { _ = try captured.verifyAccess(); return false } catch { return true }
        }.value
        precondition(vfsRejected && NativeGate.shared.balanced(), "worker rechecks VFS and balances native reservation")
        EagleAccessComposition.route = nil
        precondition(!EaglePosterBoardAccesses.usesLaraRoute)
        print("PASS: real Lara PosterBoard composition captures actor-safe readiness and rejects stale/foreign worker access; legacy adapters unchanged")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-lara-poster-adapter-") as directory:
    folder = Path(directory)
    harness = folder / "harness.swift"
    harness.write_text(HARNESS)
    binary = folder / "check"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(ROOT / "EagleSources/EagleCore/Access/EagleAccessRoute.swift"),
        str(ROOT / "EagleSources/EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
        str(ROOT / "EagleSources/EagleCore/PosterBoard/EagleLaraPosterBoardStore.swift"),
        str(ROOT / "EagleSources/EagleAdapters/PosterBoard/EagleLaraPosterBoardAccess.swift"),
        str(ROOT / "EagleSources/EagleServices/Wallpapers/EaglePosterBoardLaraWriter.swift"),
        str(adapters), str(harness), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
