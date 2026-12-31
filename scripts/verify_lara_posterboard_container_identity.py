#!/usr/bin/env python3
"""Run the actual Store on owned directories and FD-bound owner xattrs only.

The lease is an inert generation fake. No device, access engine, app or IPA is
used; metadata, xattrs, publication and recovery execute through host Darwin.
"""
import ast
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "build/wallpaper-upstream-comparison-155/independent-identity"
WORK.mkdir(parents=True, exist_ok=True)
tree = ast.parse((ROOT / "scripts/verify_lara_posterboard.py").read_text())
base = next(ast.literal_eval(node.value) for node in tree.body
            if isinstance(node, ast.Assign)
            and any(isinstance(target, ast.Name) and target.id == "HARNESS" for target in node.targets))
prefix = base.split("@main struct Check {", 1)[0]

HARNESS = r'''
nonisolated struct CaseFailure: Error { let detail: String }
nonisolated func expect(_ condition: Bool, _ detail: String) throws {
    if !condition { throw CaseFailure(detail: detail) }
}
nonisolated func isRejected(_ operation: () throws -> Void) -> Bool {
    do { try operation(); return false } catch { return true }
}
nonisolated final class OwnerLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
    func contains(_ value: String) -> Bool { lock.lock(); defer { lock.unlock() }; return values.contains { $0.contains(value) } }
}
nonisolated func container(_ f: Fixture) -> URL { f.containers.appendingPathComponent(f.containerID) }
nonisolated func metadata(_ f: Fixture) -> URL { container(f).appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist") }
nonisolated func removeMetadata(_ f: Fixture) throws { try FileManager.default.removeItem(at: metadata(f)) }
nonisolated func setOwner(_ f: Fixture, _ name: String, _ bytes: Data, at url: URL? = nil) throws {
    let fd = open((url ?? container(f)).path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    try expect(fd >= 0, "owned fixture directory opens nofollow")
    defer { close(fd) }
    let status = bytes.withUnsafeBytes { fsetxattr(fd, name, $0.baseAddress, $0.count, 0, 0) }
    try expect(status == 0, "own xattr setup failed errno=\(errno)")
}
nonisolated let legacyOwner = "com.apple.containermanager.identifier"
nonisolated let identityOwner = "com.apple.containermanager.identity"
nonisolated func ownerBytes() -> Data { Data("com.apple.PosterBoard".utf8) }
nonisolated func service(_ f: Fixture, _ log: OwnerLog) -> EagleLaraPosterBoardStore {
    EagleLaraPosterBoardStore(root: f.receipts, containers: f.containers,
        machine: "iPhone17,2", build: "24B156", session: f.lease.session(), diagnostic: { log.append($0) })
}
nonisolated func untouched(_ f: Fixture) throws -> Bool {
    try EagleLaraPosterBoardStore.providers.allSatisfy {
        try FileManager.default.contentsOfDirectory(atPath: f.target($0).path).isEmpty
    }
}

@main struct IdentityChecks {
    static func main() throws {
        var passed = 0
        var failures: [String] = []
        func check(_ name: String, _ body: () throws -> Void) {
            do { try body(); passed += 1; print("PASS: " + name) }
            catch { failures.append(name); print("FAIL: \(name): \(error)") }
        }
        check("metadata missing + exact legacy FD attribute verifies and restores only owned descriptor") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog()
            try removeMetadata(f); try setOwner(f, legacyOwner, ownerBytes())
            let s = service(f, log); let proof = try s.verifyAccess()
            try expect(proof.writeProbeVerified && log.contains("attributeMatches=1"), "FD identity and scratch proof are independently required")
            let installed = try s.install(descriptor: f.descriptor(), provider: f.provider)
            let foreign = f.target().appendingPathComponent("foreign")
            try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: false)
            try s.restore(at: installed.destination)
            try expect(!FileManager.default.fileExists(atPath: installed.destination.path) && FileManager.default.fileExists(atPath: foreign.path) && f.lease.balanced(), "selective Restore keeps foreign data and closes exact captured lease")
        }
        if geteuid() != 0 {
            check("metadata EACCES + exact FD owner attribute remains usable") {
                let f = try Fixture(); defer { f.close() }; let log = OwnerLog()
                try setOwner(f, legacyOwner, ownerBytes())
                try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: metadata(f).path)
                defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadata(f).path) }
                let fd = open(metadata(f).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                let denied = errno; if fd >= 0 { close(fd) }
                try expect(fd < 0 && denied == EACCES, "actual local open denied, not simulated")
                try expect(try service(f, log).verifyAccess().writeProbeVerified, "existing directory FD xattrs resolve denied file metadata")
                try expect(log.contains("metadataReadable=0") && log.contains("attributeMatches=1") && f.lease.balanced(), "known failure stage and fallback are observable")
            }
        }
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            check("identity plist \(format) exact typed identifier") {
                let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
                let bytes = try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": "com.apple.PosterBoard"], format: format, options: 0)
                try setOwner(f, identityOwner, bytes)
                try expect(try service(f, log).verifyAccess().writeProbeVerified && f.lease.balanced(), "typed property-list identity can be read on same FD")
            }
        }
        check("single explicit text identifier and optional legacy terminator") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
            try setOwner(f, legacyOwner, ownerBytes() + Data([0]))
            try setOwner(f, identityOwner, Data("identifier: com.apple.PosterBoard\n".utf8))
            try expect(try service(f, log).verifyAccess().writeProbeVerified && f.lease.balanced(), "all present identity attributes agree")
        }
        for (name, bytes) in [
            (legacyOwner, Data("com.apple.PosterBoard.other".utf8)),
            (legacyOwner, Data("com.apple.posterboard".utf8)),
            (legacyOwner, ownerBytes() + Data([0, 0])),
            (identityOwner, Data("com.apple.PosterBoard".utf8)),
            (identityOwner, Data("identifier: com.apple.other\n".utf8)),
            (identityOwner, Data("identifier: com.apple.PosterBoard\nidentifier: com.apple.other\n".utf8)),
            (identityOwner, Data("identifier: com.apple.PosterBoard\0".utf8)),
        ] {
            check("untrusted or conflicting attribute \(name) \(bytes.count)B is not identity") {
                let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
                try setOwner(f, name, bytes)
                try expect(isRejected { _ = try service(f, log).verifyAccess() } && untouched(f) && f.lease.balanced(), "no substring, case or multi-owner guess publishes")
            }
        }
        check("two present owner attributes conflict") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
            try setOwner(f, legacyOwner, ownerBytes()); try setOwner(f, identityOwner, Data("identifier: com.apple.other".utf8))
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && untouched(f), "one exact attribute cannot override another foreign one")
        }
        check("readable foreign metadata stays decisive despite exact xattr") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog()
            try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": "com.apple.other"], format: .binary, options: 0).write(to: metadata(f))
            try setOwner(f, legacyOwner, ownerBytes())
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && log.contains("attributeChecks=0") && untouched(f), "fallback never overrides readable identity")
        }
        check("corrupt readable metadata does not trigger fallback") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog()
            try Data("not a property list".utf8).write(to: metadata(f)); try setOwner(f, legacyOwner, ownerBytes())
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && log.contains("attributeChecks=0") && untouched(f), "only allowed open errors permit fallback")
        }
        check("metadata symlink is refused without xattr fallback") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog()
            let saved = f.root.appendingPathComponent("original-metadata"); try FileManager.default.moveItem(at: metadata(f), to: saved)
            try FileManager.default.createSymbolicLink(at: metadata(f), withDestinationURL: saved); try setOwner(f, legacyOwner, ownerBytes())
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && log.contains("attributeChecks=0") && untouched(f), "openat nofollow is preserved")
        }
        check("metadata FD read failure does not trigger fallback") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog()
            try FileManager.default.linkItem(at: metadata(f), to: f.root.appendingPathComponent("metadata-hardlink")); try setOwner(f, legacyOwner, ownerBytes())
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && log.contains("attributeChecks=0") && untouched(f), "invalid metadata FD link count never causes alternate identity")
        }
        check("attribute over64KiB is rejected") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
            try setOwner(f, legacyOwner, Data(repeating: 65, count: 64 * 1024 + 1))
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && log.contains("attributeFailures=1") && untouched(f), "reader cap fails before publication")
        }
        check("two xattr-identified containers remain ambiguous") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f); try setOwner(f, legacyOwner, ownerBytes())
            let other = f.containers.appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at: container(f), to: other); try setOwner(f, legacyOwner, ownerBytes(), at: other)
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && log.contains("result=ambiguous") && untouched(f), "all candidates still undergo unique-target checks")
        }
        check("foreign replacement is not removed by Restore after xattr discovery") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f); try setOwner(f, legacyOwner, ownerBytes())
            let s = service(f, log); let installed = try s.install(descriptor: f.descriptor(), provider: f.provider)
            let parked = f.root.appendingPathComponent("original-owned"); try FileManager.default.moveItem(at: installed.destination, to: parked)
            try FileManager.default.copyItem(at: parked, to: installed.destination)
            try expect(isRejected { try s.restore(at: installed.destination) } && FileManager.default.fileExists(atPath: parked.path) && FileManager.default.fileExists(atPath: installed.destination.path) && f.lease.balanced(), "recorded inode custody remains authoritative")
        }
        check("malformed plist-looking attribute cannot become a text identity") {
            let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
            let malformed = "<plist><dict>\nidentifier: com.apple.PosterBoard\n"
            try setOwner(f, identityOwner, Data(malformed.utf8))
            try expect(isRejected { _ = try service(f, log).verifyAccess() } && untouched(f), "failed plist parse is not permission to reinterpret a line in malformed markup")
        }
        for blob in [
            "  \n<plist><dict>\nidentifier: com.apple.PosterBoard\n",
            "bplist00broken\nidentifier: com.apple.PosterBoard\n",
            "\u{1}\nidentifier: com.apple.PosterBoard\n",
            "\u{FEFF}<plist>\nidentifier: com.apple.PosterBoard\n",
        ] {
            check("invalid XML/binary/control format cannot become text identifier \(blob.utf8.count)B") {
                let f = try Fixture(); defer { f.close() }; let log = OwnerLog(); try removeMetadata(f)
                try setOwner(f, identityOwner, Data(blob.utf8))
                try expect(isRejected { _ = try service(f, log).verifyAccess() } && untouched(f), "unsupported or nontext framing is rejected")
            }
        }
        print("RESULT: \(passed) passed; \(failures.count) failed")
        if !failures.isEmpty { exit(1) }
        print("PASS: FD-bound container identity suite; owned host directories, no engine/device")
    }
}
'''

harness = WORK / "check.swift"
harness.write_text(prefix + HARNESS)
store_source = ROOT / "EagleSources/EagleCore/PosterBoard/EagleLaraPosterBoardStore.swift"
(WORK / "Store.executed.swift").write_bytes(store_source.read_bytes())
for version in ("5", "6"):
    binary = WORK / ("check-swift" + version)
    command = ["xcrun", "swiftc", "-parse-as-library", "-swift-version", version,
               "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
               str(ROOT / "EagleSources/EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
               str(WORK / "Store.executed.swift"),
               str(harness), "-o", str(binary)]
    compiled = subprocess.run(command, capture_output=True, text=True, timeout=60)
    (WORK / ("swift" + version + "-compile.log")).write_text(compiled.stdout + compiled.stderr)
    compiled.check_returncode()
    result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
    (WORK / ("swift" + version + ".log")).write_text(result.stdout + result.stderr)
    print(result.stdout, end="")
    result.check_returncode()
