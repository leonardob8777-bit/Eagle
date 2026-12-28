#!/usr/bin/env python3
"""Exercise Lara's direct PosterBoard custody on temporary host directories.

No kernel engine, App Group bridge, wallpaper service or device path is used.
The native generation/profile gate is simulated; actual rename, fsync, receipts
and file fingerprints run against owned fixtures on the Mac.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HARNESS = r'''
import Darwin
import Foundation

nonisolated final class Lease: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 7
    private var available = true
    private var ready = true
    private var entered = 0
    private var ended = 0
    func setGeneration(_ value: UInt64) { lock.lock(); generation = value; lock.unlock() }
    func setAvailable(_ value: Bool) { lock.lock(); available = value; lock.unlock() }
    func setReady(_ value: Bool) { lock.lock(); ready = value; lock.unlock() }
    func begin(_ requested: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard available, generation == requested else { return false }
        entered += 1; return true
    }
    func end() { lock.lock(); ended += 1; lock.unlock() }
    func check() -> Bool { lock.lock(); defer { lock.unlock() }; return ready }
    func balanced() -> Bool { lock.lock(); defer { lock.unlock() }; return entered == ended }
    func session(_ requested: UInt64 = 7) -> EagleLaraPosterBoardSession {
        EagleLaraPosterBoardSession(generation: requested, begin: { self.begin($0) },
                                   end: { self.end() }, isReady: { self.check() })
    }
}

nonisolated final class Fixture: @unchecked Sendable {
    let root: URL
    let containers: URL
    let receipts: URL
    let containerID = UUID().uuidString.uppercased()
    let lease = Lease()
    let provider = EagleLaraPosterBoardStore.providers[0]
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lara-poster-" + UUID().uuidString)
        containers = root.appendingPathComponent("containers", isDirectory: true)
        receipts = root.appendingPathComponent("owned-recovery", isDirectory: true)
        let container = containers.appendingPathComponent(containerID, isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        let metadata = try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": "com.apple.PosterBoard"], format: .binary, options: 0)
        try metadata.write(to: container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"))
        for provider in EagleLaraPosterBoardStore.providers {
            try FileManager.default.createDirectory(at: target(provider), withIntermediateDirectories: true)
        }
    }
    func target(_ provider: String? = nil) -> URL {
        containers.appendingPathComponent(containerID)
            .appendingPathComponent("Library/Application Support/PRBPosterExtensionDataStore/61/Extensions")
            .appendingPathComponent(provider ?? self.provider).appendingPathComponent("descriptors")
    }
    func descriptor(_ name: String = "source", byte: UInt8 = 7) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("versions/1"), withIntermediateDirectories: true)
        for required in ["com.apple.posterkit.provider.descriptor.identifier", "com.apple.posterkit.role.identifier", "providerInfo.plist"] {
            try Data(repeating: byte, count: 64).write(to: url.appendingPathComponent(required))
        }
        try Data(repeating: byte, count: 128).write(to: url.appendingPathComponent("versions/1/payload"))
        return url
    }
    func store(generation: UInt64 = 7, session: Bool = true,
               hook: @escaping @Sendable (EagleLaraPosterBoardStore.Checkpoint, URL, URL) throws -> Void = { _, _, _ in }) -> EagleLaraPosterBoardStore {
        EagleLaraPosterBoardStore(root: receipts, containers: containers,
            machine: "iPhone17,2", build: "24B156", session: session ? lease.session(generation) : nil, checkpoint: hook)
    }
    func descriptors() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: target().path).filter { !$0.hasPrefix(".") }
    }
    func ledger() throws -> [[String: Any]] {
        let directory = receipts.appendingPathComponent("receipts")
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map {
                try JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as! [String: Any]
            }
    }
    func close() { try? FileManager.default.removeItem(at: root) }
}
nonisolated enum SimulatedCrash: Error { case now }
nonisolated func require(_ condition: Bool, _ message: String) {
    guard condition else { fatalError("FAIL: " + message) }
}
nonisolated func rejects(_ message: String, _ operation: () throws -> Void) {
    do { try operation(); fatalError("FAIL: accepted " + message) } catch {}
}

@main struct Check {
    static func main() throws {
        // Real direct publication and selective restore retain the owned inode.
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let store = f.store()
            let probe = try store.verifyAccess()
            require(probe.canRead && probe.canWrite && probe.writeProbeVerified, "actual destination scratch proof")
            let installed = try store.install(descriptor: source, provider: f.provider)
            require(installed.wasCreated && FileManager.default.fileExists(atPath: installed.destination.path), "fresh descriptor published")
            require(store.latestInstalledDestination == installed.destination, "owned receipt exposes exact destination")
            let bytes = try Data(contentsOf: installed.destination.appendingPathComponent("versions/1/payload"))
            require(bytes == Data(repeating: 7, count: 128), "published bytes read back")
            f.lease.setGeneration(8)
            rejects("stale captured generation") { try store.restore(at: installed.destination) }
            let next = f.store(generation: 8)
            try next.restore(at: installed.destination)
            require(!FileManager.default.fileExists(atPath: installed.destination.path), "owned item leaves PosterBoard")
            require(next.latestInstalledDestination == nil, "verified restore retires active receipt")
            let records = try f.ledger().filter { $0["kind"] as? String == "descriptor" }
            require(records.count == 1 && records[0]["phase"] as? String == "quarantined", "durable terminal custody receipt")
            let parked = f.receipts.appendingPathComponent("work").appendingPathComponent(records[0]["id"] as! String).appendingPathComponent("quarantine/versions/1/payload")
            require(try Data(contentsOf: parked) == bytes, "Restore retains owned content in quarantine")
            require(FileManager.default.fileExists(atPath: source.path) && f.lease.balanced(), "source retained and leases balanced")
        }
        // Busy/expired/profile-failed sessions cannot even create a receipt root.
        for variant in ["unprepared", "busy", "generation", "profile"] {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            if variant == "busy" { f.lease.setAvailable(false) }
            if variant == "generation" { f.lease.setGeneration(8) }
            if variant == "profile" { f.lease.setReady(false) }
            let store = f.store(session: variant != "unprepared")
            rejects(variant) { _ = try store.install(descriptor: source, provider: f.provider) }
            require(!FileManager.default.fileExists(atPath: f.receipts.path), "rejected access leaves recovery directory untouched")
            require(try f.descriptors().isEmpty, "rejected access never publishes")
            require(f.lease.balanced(), "rejected access reservation balanced")
        }
        // A collision after intent publication never replaces another poster.
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor(), foreign = try f.descriptor("foreign", byte: 9)
            let store = f.store { stage, original, _ in
                if stage == .beforePublish { try FileManager.default.copyItem(at: foreign, to: original) }
            }
            rejects("exclusive collision") { _ = try store.install(descriptor: source, provider: f.provider) }
            let destination = try requireDestination(store)
            let foreignBytes = try Data(contentsOf: destination.appendingPathComponent("versions/1/payload"))
            require(foreignBytes == Data(repeating: 9, count: 128), "foreign collision preserved")
            try f.store().restore(at: destination)
            require(try Data(contentsOf: destination.appendingPathComponent("versions/1/payload")) == foreignBytes,
                    "staged-only recovery never removes foreign collision")
        }
        // Crashes on either side of publication remain recoverable by a new session.
        for crashPoint in [EagleLaraPosterBoardStore.Checkpoint.beforePublish, .afterPublish] {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let store = f.store { stage, _, _ in if stage == crashPoint { throw SimulatedCrash.now } }
            rejects("publication crash") { _ = try store.install(descriptor: source, provider: f.provider) }
            let destination = try requireDestination(store)
            f.lease.setGeneration(8)
            try f.store(generation: 8).restore(at: destination)
            require(!FileManager.default.fileExists(atPath: destination.path), "crash recovery removes only owned publication")
        }
        // Race: replace the previously verified owned poster just before move.
        for collisionOnReturn in [false, true] {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor(), foreign = try f.descriptor("foreign", byte: 9)
            let installed = try f.store().install(descriptor: source, provider: f.provider)
            let displaced = f.root.appendingPathComponent("owned-displaced")
            let store = f.store { stage, original, _ in
                guard !original.lastPathComponent.hasPrefix(".") else { return }
                if stage == .beforeQuarantine {
                    try FileManager.default.moveItem(at: original, to: displaced)
                    try FileManager.default.copyItem(at: foreign, to: original)
                }
                if stage == .afterQuarantine && collisionOnReturn {
                    try FileManager.default.copyItem(at: foreign, to: original)
                }
            }
            rejects("foreign restore race") { try store.restore(at: installed.destination) }
            require(FileManager.default.fileExists(atPath: displaced.path), "original owned poster was not deleted")
            require(try Data(contentsOf: installed.destination.appendingPathComponent("versions/1/payload")) == Data(repeating: 9, count: 128),
                    "foreign descriptor returned or collision preserved")
            let record = try f.ledger().first { $0["kind"] as? String == "descriptor" }!
            require(record["phase"] as? String == "recoveryRequired", "foreign race never reports Restore success")
            if collisionOnReturn {
                let parked = f.receipts.appendingPathComponent("work").appendingPathComponent(record["id"] as! String).appendingPathComponent("quarantine/versions/1/payload")
                require(try Data(contentsOf: parked) == Data(repeating: 9, count: 128), "unreturnable foreign object retained")
            }
        }
        // The durable Restore intent is recoverable before the atomic move too.
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let installed = try f.store().install(descriptor: source, provider: f.provider)
            let crash = f.store { stage, original, _ in
                if stage == .beforeQuarantine && !original.lastPathComponent.hasPrefix(".") { throw SimulatedCrash.now }
            }
            rejects("crash before quarantine") { try crash.restore(at: installed.destination) }
            require(FileManager.default.fileExists(atPath: installed.destination.path), "pre-move crash preserves the owned descriptor")
            try f.store().restore(at: installed.destination)
            require(!FileManager.default.fileExists(atPath: installed.destination.path), "pre-move Restore intent recovers")
        }
        // A probe interrupted around quarantine is also recovered by the next
        // explicit access check; no descriptor is ever installed by this path.
        for crashPoint in [EagleLaraPosterBoardStore.Checkpoint.beforeQuarantine, .afterQuarantine] {
            let f = try Fixture(); defer { f.close() }
            let crash = f.store { stage, original, _ in
                if stage == crashPoint && original.lastPathComponent.hasPrefix(".eagle-lara-probe-") {
                    throw SimulatedCrash.now
                }
            }
            rejects("scratch crash") { _ = try crash.verifyAccess() }
            let proof = try f.store().verifyAccess()
            let descriptors = try f.descriptors()
            require(proof.writeProbeVerified && descriptors.isEmpty, "scratch recovery keeps wallpaper collection unchanged")
            require(try f.ledger().allSatisfy { $0["phase"] as? String == "quarantined" }, "scratch custody recovered durably")
        }
        // Crash after quarantine is committed only after identity and bytes are checked.
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let installed = try f.store().install(descriptor: source, provider: f.provider)
            let crash = f.store { stage, original, _ in
                if stage == .afterQuarantine && !original.lastPathComponent.hasPrefix(".") { throw SimulatedCrash.now }
            }
            rejects("quarantine crash") { try crash.restore(at: installed.destination) }
            require(crash.latestInstalledDestination != nil, "interrupted Restore remains pending")
            try f.store().restore(at: installed.destination)
            require(f.store().latestInstalledDestination == nil, "owned quarantine recovered and verified")
        }
        // Links and malformed receipts cannot redirect a publication or Restore.
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let payload = source.appendingPathComponent("versions/1/payload")
            try FileManager.default.removeItem(at: payload)
            try FileManager.default.createSymbolicLink(at: payload, withDestinationURL: f.root.appendingPathComponent("absent"))
            rejects("descriptor link") { _ = try f.store().install(descriptor: source, provider: f.provider) }
            require(try f.descriptors().isEmpty, "descriptor symlink never publishes")
        }
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let real = f.root.appendingPathComponent("foreign-target")
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
            try FileManager.default.removeItem(at: f.target())
            try FileManager.default.createSymbolicLink(at: f.target(), withDestinationURL: real)
            rejects("target directory link") { _ = try f.store().install(descriptor: source, provider: f.provider) }
            require(try FileManager.default.contentsOfDirectory(atPath: real.path).isEmpty, "target link never followed")
        }
        do {
            let f = try Fixture(); defer { f.close() }
            let source = try f.descriptor()
            let installed = try f.store().install(descriptor: source, provider: f.provider)
            let folder = f.receipts.appendingPathComponent("receipts")
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                var value = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
                if value["kind"] as? String == "descriptor" {
                    value["targetName"] = "../foreign"
                    try JSONSerialization.data(withJSONObject: value).write(to: url, options: .atomic)
                }
            }
            rejects("malformed receipt") { try f.store().restore(at: installed.destination) }
            require(FileManager.default.fileExists(atPath: installed.destination.path), "invalid receipt cannot authorize mutation")
        }
        print("PASS: Lara PosterBoard scratch proof, exclusive publication, owned quarantine, generation rejection and crash/race recovery")
    }
    static func requireDestination(_ store: EagleLaraPosterBoardStore) throws -> URL {
        guard let url = store.latestInstalledDestination else { throw SimulatedCrash.now }; return url
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-lara-poster-check-") as directory:
    folder = Path(directory)
    harness = folder / "check.swift"
    harness.write_text(HARNESS)
    binary = folder / "check"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(ROOT / "EagleSources/EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
        str(ROOT / "EagleSources/EagleCore/PosterBoard/EagleLaraPosterBoardStore.swift"),
        str(harness), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=60)
