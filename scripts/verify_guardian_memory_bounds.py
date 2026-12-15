#!/usr/bin/env python3
"""Run the real Guardian listing/read paths against large and replaced files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()


def declaration(marker: str) -> str:
    start = SOURCE.index(marker)
    index = SOURCE.index("{", start) + 1
    depth = 1
    while depth:
        depth += (SOURCE[index] == "{") - (SOURCE[index] == "}")
        index += 1
    return SOURCE[start:index]


types = "\n".join(declaration(marker) for marker in (
    "enum EagleGuardianError:",
    "struct EagleGuardianManifestEntry:",
    "struct EagleGuardianCheckpoint:",
    "struct EagleGuardianCheckpointReference:",
    "enum EagleIntegrity {",
))
assert "snapshotPayload" not in declaration("struct EagleGuardianCheckpointReference:")
archive = declaration("    func archive(_ snapshot:")
assert "data.count <= maximumEncodedCheckpointBytes" in archive
assert "publishedIdentity.removeIfOwned(at: url)" in archive
methods = "\n".join(declaration(marker) for marker in (
    "    func refresh()",
    "    func loadForRestore(_ reference:",
    "    private func matchesListedFile(",
    "    private func readVerifiedCheckpoint(",
    "    func delete(_ reference:",
    "    private func pruneIfNeeded()",
))

swift = r'''
import CryptoKit
import Darwin
import Foundation

enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
enum CompleteStyleComponent: String {
    case passcode, card, wallpaper
    var title: String { rawValue }
}
'''
swift += types + "\n"
swift += r'''
final class GuardianStore {
    var checkpoints: [EagleGuardianCheckpointReference] = []
    var invalidCheckpointCount = 0
    var additionalCheckpointCount = 0
    private let fm = FileManager.default
    private let directory: URL
    private let maximumCheckpoints = 12
    private let maximumScannedFiles = 64
    private let maximumEncodedCheckpointBytes = 196 * 1024 * 1024
    private let maximumEagerVerificationBytes = 8 * 1024 * 1024
    private var eligibleReferences: [EagleGuardianCheckpointReference] = []
    init(directory: URL) { self.directory = directory }
    func testPruneAfterArchive() { pruneIfNeeded() }
'''
swift += methods + "\n}\n"
swift += r'''
enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let store = GuardianStore(directory: root)
    static func require(_ okay: @autoclosure () -> Bool, _ message: String) {
        if !okay() { print("FAIL: \(message)"); exit(1) }
    }
    static func makeCheckpoint(id: UUID, createdAt: Date, bytes: Int) throws -> EagleGuardianCheckpoint {
        let sizes = bytes > 8 * 1024 * 1024
            ? [bytes / 2, bytes - bytes / 2] : [bytes]
        let files = sizes.enumerated().map { index, size in
            CompleteStyleFileSnapshot(
                path: "/var/mobile/Library/Caches/TelephonyUI-15/other-\(index).png",
                data: Data(repeating: UInt8(7 + index), count: size)
            )
        }
        let snapshot = CompleteStyleUndoSnapshot(
            createdAt: createdAt, previousActiveName: nil,
            previousActivePackID: nil, previousVisualPackID: nil,
            passcodeFiles: files, cardFile: nil, installedWallpaperPaths: [],
            changedComponents: ["passcode"]
        )
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payload = try encoder.encode(snapshot)
        return EagleGuardianCheckpoint(
            formatVersion: 1, id: id, createdAt: createdAt,
            title: "Point \(id.uuidString.prefix(4))", components: ["passcode"],
            snapshotPayload: payload, snapshotDigest: EagleIntegrity.digest(payload),
            manifest: files.map { file in EagleGuardianManifestEntry(
                path: file.path, byteCount: file.data.count,
                digest: EagleIntegrity.digest(file.data)) }
        )
    }
    static func write(_ checkpoint: EagleGuardianCheckpoint, modifiedAt: Date,
                      directory: URL = root) throws -> URL {
        let url = directory.appendingPathComponent(checkpoint.id.uuidString).appendingPathExtension("guardian")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(checkpoint).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
        return url
    }
}

let base = Date(timeIntervalSince1970: 1_800_000_000)
var written: [URL] = []
for index in 0..<12 {
    let checkpoint = try Fixture.makeCheckpoint(
        id: UUID(), createdAt: base.addingTimeInterval(Double(index)),
        bytes: 9 * 1024 * 1024)
    written.append(try Fixture.write(
        checkpoint, modifiedAt: base.addingTimeInterval(Double(index))))
}
let small = try Fixture.makeCheckpoint(
    id: UUID(), createdAt: base.addingTimeInterval(12), bytes: 32)
let smallURL = try Fixture.write(small, modifiedAt: base.addingTimeInterval(12))
let sparse = Fixture.root.appendingPathComponent(UUID().uuidString).appendingPathExtension("guardian")
let sparseFD = Darwin.open(sparse.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
Fixture.require(sparseFD >= 0, "could not create sparse oversized fixture")
Fixture.require(Darwin.ftruncate(sparseFD, 197 * 1024 * 1024) == 0,
                "could not size sparse fixture")
_ = Darwin.close(sparseFD)
let wrongName = Fixture.root.appendingPathComponent(UUID().uuidString)
    .appendingPathExtension("guardian")
let wrongEncoder = PropertyListEncoder()
wrongEncoder.outputFormat = .binary
try wrongEncoder.encode(small).write(to: wrongName, options: .atomic)

Fixture.store.refresh()
Fixture.require(Fixture.store.checkpoints.count == 12,
                "Guardian did not keep twelve recent references")
Fixture.require(Fixture.store.invalidCheckpointCount == 2,
                "oversized sparse or mismatched UUID checkpoint was not rejected")
Fixture.require(Fixture.store.additionalCheckpointCount == 1,
                "older point was silently hidden")
Fixture.require(Fixture.store.checkpoints.filter { !$0.verifiedAtRefresh }.count == 11,
                "large points should be deferred without retaining payloads")
Fixture.store.testPruneAfterArchive()
Fixture.require(FileManager.default.fileExists(atPath: written[0].path) &&
                Fixture.store.additionalCheckpointCount == 1,
                "prune compared unverified mtime with checkpoint createdAt and removed an original")
let largeReference = Fixture.store.checkpoints.first { !$0.verifiedAtRefresh }!
let verifiedLarge = try Fixture.store.loadForRestore(largeReference)
let verifiedSnapshot = try verifiedLarge.verifiedSnapshot()
Fixture.require(verifiedSnapshot.passcodeFiles.count == 2 &&
                verifiedSnapshot.passcodeFiles.allSatisfy { $0.data.count <= 8 * 1024 * 1024 },
                "large point was not verified when selected")
Fixture.require(verifiedLarge.snapshotPayload.count > 8 * 1024 * 1024,
                "large point did not load on demand")

let smallReference = Fixture.store.checkpoints.first { $0.verifiedAtRefresh }!
let truncatedFD = Darwin.open(smallURL.path, O_WRONLY | O_TRUNC | O_CLOEXEC)
Fixture.require(truncatedFD >= 0, "could not mutate listed checkpoint in place")
var one: UInt8 = 9
Fixture.require(Darwin.write(truncatedFD, &one, 1) == 1,
                "could not write in-place mutation")
_ = Darwin.close(truncatedFD)
Fixture.require(EagleOwnedFileIdentity(regularFileAt: smallURL) == smallReference.identity,
                "in-place mutation changed inode unexpectedly")
Fixture.store.delete(smallReference)
Fixture.require(FileManager.default.fileExists(atPath: smallURL.path),
                "delete removed a checkpoint whose size or mtime changed after listing")
let replacement = try Fixture.makeCheckpoint(
    id: small.id, createdAt: base.addingTimeInterval(30), bytes: 32)
_ = try Fixture.write(replacement, modifiedAt: base.addingTimeInterval(30))
var rejectedReplacement = false
do { _ = try Fixture.store.loadForRestore(smallReference) }
catch { rejectedReplacement = true }
Fixture.require(rejectedReplacement, "replaced checkpoint changed after listing")
Fixture.store.refresh()
let currentSmall = Fixture.store.checkpoints.first {
    $0.url.lastPathComponent == smallURL.lastPathComponent
}
Fixture.require(currentSmall != nil,
                "replaced small checkpoint was not listed after a fresh verification")
Fixture.store.delete(currentSmall!)
Fixture.require(Fixture.store.additionalCheckpointCount == 0,
                "older point did not become visible after deleting a newer point")
Fixture.require(FileManager.default.fileExists(atPath: written[0].path),
                "refresh deleted an older checkpoint")
Fixture.require(FileManager.default.fileExists(atPath: sparse.path),
                "refresh deleted the oversized file")
Fixture.require(FileManager.default.fileExists(atPath: wrongName.path),
                "refresh deleted the mismatched-ID file")
let smallRoot = Fixture.root.appendingPathComponent("small", isDirectory: true)
try FileManager.default.createDirectory(at: smallRoot, withIntermediateDirectories: true)
let smallStore = GuardianStore(directory: smallRoot)
var smallWritten: [URL] = []
for index in 0..<13 {
    let checkpoint = try Fixture.makeCheckpoint(
        id: UUID(), createdAt: base.addingTimeInterval(Double(index)), bytes: 32)
    smallWritten.append(try Fixture.write(
        checkpoint, modifiedAt: base.addingTimeInterval(Double(index)), directory: smallRoot))
}
smallStore.refresh()
Fixture.require(smallStore.checkpoints.count == 12 && smallStore.additionalCheckpointCount == 1,
                "refresh must show twelve small points without pruning")
Fixture.require(FileManager.default.fileExists(atPath: smallWritten[0].path),
                "refresh removed the oldest valid small checkpoint")
smallStore.testPruneAfterArchive()
Fixture.require(!FileManager.default.fileExists(atPath: smallWritten[0].path) &&
                smallStore.checkpoints.count == 12 && smallStore.additionalCheckpointCount == 0,
                "post-archive prune did not remove exactly the oldest verified small point")
Fixture.require(smallWritten.dropFirst().allSatisfy {
    FileManager.default.fileExists(atPath: $0.path)
}, "post-archive prune removed an active small point")
print("PASS: 12 large Guardian references, bounded sparse rejection, lazy verify, mutation/replacement, and safe small/large pruning")
'''

with tempfile.TemporaryDirectory(prefix="eagle-guardian-memory-bounds-") as directory:
    work = Path(directory)
    swift_path = work / "main.swift"
    swift_path.write_text(swift)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5",
        str(ROOT / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(swift_path), "-o", str(executable),
    ], check=True, timeout=120)
    subprocess.run([str(executable), str(work)], check=True, timeout=120)
