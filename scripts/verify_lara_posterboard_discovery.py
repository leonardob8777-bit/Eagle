#!/usr/bin/env python3
"""Exercise observed PosterBoard directories and receipt route custody locally.

Reuses only the existing host Fixture/Lease definitions. The real Swift store
executes against owned temporary directories; no device, backend or engine runs.
"""
import ast
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
tree = ast.parse((ROOT / "scripts/verify_lara_posterboard.py").read_text())
fixture = next(ast.literal_eval(node.value) for node in tree.body
               if isinstance(node, ast.Assign)
               and any(isinstance(target, ast.Name) and target.id == "HARNESS" for target in node.targets))
PREFIX = fixture.split("@main struct Check {", 1)[0]
MAIN = r'''
nonisolated final class DiscoveryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    func contains(_ text: String) -> Bool { lock.lock(); defer { lock.unlock() }; return lines.contains { $0.contains(text) } }
}
nonisolated func storeRoot(_ f: Fixture) -> URL {
    f.target().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}
nonisolated func store(_ f: Fixture, _ name: String) -> URL { storeRoot(f).appendingPathComponent(name, isDirectory: true) }
nonisolated func observed(_ f: Fixture, _ name: String, _ provider: String? = nil) -> URL {
    store(f, name).appendingPathComponent("Extensions").appendingPathComponent(provider ?? f.provider).appendingPathComponent("descriptors")
}
nonisolated func checked(_ f: Fixture, _ log: DiscoveryLog = DiscoveryLog()) -> EagleLaraPosterBoardStore {
    EagleLaraPosterBoardStore(root: f.receipts, containers: f.containers, machine: "iPhone17,2", build: "24B156",
        session: f.lease.session(), diagnostic: { log.append($0) })
}
nonisolated func changeRecord(_ f: Fixture, version: Int, name: String?) throws {
    let receipts = f.receipts.appendingPathComponent("receipts")
    for url in try FileManager.default.contentsOfDirectory(at: receipts, includingPropertiesForKeys: nil) {
        var record = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        guard record["kind"] as? String == "descriptor" else { continue }
        record["version"] = version
        record["storeName"] = name
        try JSONSerialization.data(withJSONObject: record, options: .sortedKeys).write(to: url)
    }
    let latest = f.receipts.appendingPathComponent("latest.json")
    var marker = try JSONSerialization.jsonObject(with: Data(contentsOf: latest)) as! [String: Any]
    marker["version"] = version; marker["storeName"] = name
    try JSONSerialization.data(withJSONObject: marker, options: .sortedKeys).write(to: latest)
}
nonisolated func contents(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path) }
nonisolated func sameDirectory(_ lhs: URL, _ rhs: URL) -> Bool {
    var a = stat(), b = stat()
    return lstat(lhs.path, &a) == 0 && lstat(rhs.path, &b) == 0 &&
        a.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) && b.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
        a.st_dev == b.st_dev && a.st_ino == b.st_ino
}
@main struct DiscoveryChecks {
    static func main() throws {
        var count = 0
        // The directory name is synthetic, not an assertion about any iPhone.
        do {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            try FileManager.default.moveItem(at: store(f, "61"), to: store(f, "73"))
            let service = checked(f, log)
            let proof = try service.verifyAccess()
            require(proof.writeProbeVerified && proof.detail.contains("store=73"), "Existing alternative layout is resolved and probed")
            let installed = try service.install(descriptor: f.descriptor(), provider: f.provider)
            require(sameDirectory(installed.destination.deletingLastPathComponent(), observed(f, "73")), "Apply uses the observed directory inode despite Mac /var aliases and URL directory flags")
            require(service.latestInstalledDestination == installed.destination, "Index preserves the real path")
            let records = try f.ledger().filter { $0["kind"] as? String == "descriptor" }
            require(records.first?["version"] as? Int == 2 && records.first?["storeName"] as? String == "73", "Receipt records the observed route before publication")
            try service.restore(at: installed.destination)
            require(!FileManager.default.fileExists(atPath: installed.destination.path) && service.latestInstalledDestination == nil, "Restore quarantines only the recorded route")
            require(log.contains("selectedStore=\"73\"") && log.contains("recordedRoute=true") && f.lease.balanced(), "Discovery is traceable and the session is balanced")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            try FileManager.default.copyItem(at: store(f, "61"), to: store(f, "73"))
            rejects("multiple existing stores") { _ = try checked(f, log).verifyAccess() }
            require(log.contains("result=ambiguous") && log.contains("targets=2"), "Ambiguity is explicit")
            for provider in EagleLaraPosterBoardStore.providers {
                require(try contents(observed(f, "61", provider)).isEmpty && contents(observed(f, "73", provider)).isEmpty, "Ambiguous targets remain untouched")
            }
            require(f.lease.balanced(), "Ambiguous discovery closes its session"); count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            for provider in EagleLaraPosterBoardStore.providers { try FileManager.default.removeItem(at: f.target(provider)) }
            rejects("missing descriptor leaves") { _ = try checked(f, log).verifyAccess() }
            require(!FileManager.default.fileExists(atPath: f.target().path) && log.contains("stage=provider-descriptors") && log.contains("errno=2"), "No missing native structure is created; missing stage survives")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            let metadata = f.containers.appendingPathComponent(f.containerID).appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            let wrong = try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": "local.other"], format: .binary, options: 0)
            try wrong.write(to: metadata)
            rejects("wrong metadata owner") { _ = try checked(f, log).verifyAccess() }
            let names = try f.descriptors()
            require(log.contains("metadataReadable=1") && log.contains("matchingContainers=0") && names.isEmpty, "Known layout alone does not authorize a foreign container")
            count += 1
        }
        if geteuid() != 0 {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            let metadata = f.containers.appendingPathComponent(f.containerID).appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: metadata.path)
            rejects("unreadable metadata") { _ = try checked(f, log).verifyAccess() }
            require(log.contains("metadataFailures=1") && log.contains("errno=13"), "Permissions are distinguishable from a missing directory")
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadata.path)
            require((try f.descriptors()).isEmpty && f.lease.balanced(), "Permission failure never publishes")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            let bad = f.containers.appendingPathComponent("00000000-0000-0000-0000-000000000001")
            try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: f.containers.appendingPathComponent(f.containerID).appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"),
                to: bad.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"))
            require(try checked(f, log).verifyAccess().writeProbeVerified, "A stale matching container without a layout cannot hide a unique existing target")
            require(log.contains("matchingContainers=2") && f.lease.balanced(), "All bounded matching containers were considered")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let service = checked(f)
            let installed = try service.install(descriptor: f.descriptor(), provider: f.provider)
            try changeRecord(f, version: 1, name: nil)
            require(service.latestInstalledDestination == installed.destination, "A legacy index remains readable")
            try service.restore(at: installed.destination)
            require(!FileManager.default.fileExists(atPath: installed.destination.path), "v1 restoration on61 remains supported")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let service = checked(f)
            let installed = try service.install(descriptor: f.descriptor(), provider: f.provider)
            try changeRecord(f, version: 1, name: nil)
            try FileManager.default.moveItem(at: store(f, "61"), to: store(f, "73"))
            let moved = observed(f, "73").appendingPathComponent(installed.destination.lastPathComponent)
            rejects("legacy receipt cannot rediscover73") { try service.restore(at: installed.destination) }
            require(FileManager.default.fileExists(atPath: moved.path), "A moved original is preserved and never retargeted")
            require(service.latestInstalledDestination == installed.destination && f.lease.balanced(), "Legacy identity stays on61")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let service = checked(f)
            try FileManager.default.moveItem(at: store(f, "61"), to: store(f, "73"))
            let installed = try service.install(descriptor: f.descriptor(), provider: f.provider)
            try FileManager.default.moveItem(at: store(f, "73"), to: store(f, "74"))
            for provider in EagleLaraPosterBoardStore.providers { try FileManager.default.createDirectory(at: observed(f, "73", provider), withIntermediateDirectories: true) }
            rejects("recorded parent inode changed") { try service.restore(at: installed.destination) }
            require(FileManager.default.fileExists(atPath: observed(f, "74").appendingPathComponent(installed.destination.lastPathComponent).path), "Stale Restore preserves the original copy")
            require((try contents(observed(f, "73"))).isEmpty && f.lease.balanced(), "Replacement directory is not mutated")
            count += 1
        }
        for version in [1, 2] {
            let f = try Fixture(); defer { f.close() }; let service = checked(f)
            let installed = try service.install(descriptor: f.descriptor(), provider: f.provider)
            try changeRecord(f, version: version, name: version == 1 ? "73" : "../73")
            rejects("invalid route field") { try service.restore(at: installed.destination) }
            require(FileManager.default.fileExists(atPath: installed.destination.path) && service.latestInstalledDestination == nil, "Forged route fields do not retarget owned files")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }; let log = DiscoveryLog()
            let foreign = f.root.appendingPathComponent("foreign-store")
            try FileManager.default.moveItem(at: store(f, "61"), to: foreign)
            try FileManager.default.createSymbolicLink(at: store(f, "73"), withDestinationURL: foreign)
            rejects("store version symlink") { _ = try checked(f, log).verifyAccess() }
            require((try contents(foreign.appendingPathComponent("Extensions").appendingPathComponent(f.provider).appendingPathComponent("descriptors"))).isEmpty, "Discovery never follows an observed store link")
            count += 1
        }
        do {
            let f = try Fixture(); defer { f.close() }
            for index in 0..<32 { try FileManager.default.createDirectory(at: store(f, "observed-\(index)"), withIntermediateDirectories: false) }
            rejects("store listing cap") { _ = try checked(f).verifyAccess() }
            require((try f.descriptors()).isEmpty && f.lease.balanced(), "The32-entry bound rejects before native mutation")
            count += 1
        }
        print("PASS: \(count) PosterBoard observed-discovery, access, route-version, stale Restore and ambiguity cases; owned host directories only")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-poster-discovery-") as directory:
    work = Path(directory)
    harness = work / "check.swift"
    harness.write_text(PREFIX + MAIN)
    binary = work / "check"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(ROOT / "EagleSources/EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
        str(ROOT / "EagleSources/EagleCore/PosterBoard/EagleLaraPosterBoardStore.swift"),
        str(harness), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=60)
