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
    "struct EagleGuardianFileStamp:",
    "struct EagleGuardianPendingReference:",
    "struct EagleGuardianDiscardPreflight:",
    "enum EagleGuardianPendingStatus:",
    "enum EagleGuardianRestoreSource:",
    "struct EagleGuardianVerifiedRestore:",
    "enum EagleIntegrity {",
    "enum EagleGuardianRecoveryCodec {",
))
assert "snapshotPayload" not in declaration("struct EagleGuardianCheckpointReference:")
archive = declaration("    func archive(\n        _ snapshot:")
archive_store = declaration("    func archive(_ snapshot:")
assert "encoded.count <= maximumEncodedBytes" in archive
assert "UInt32(RENAME_EXCL)" in archive
assert "sync(directory)" in archive
assert "publishedIdentity == stagedIdentity" in archive
assert "await EagleGuardianIO.shared.archive(" in archive_store
assert "pruneIfNeeded(preserving: url.lastPathComponent)" in archive_store
methods = "\n".join(declaration(marker) for marker in (
    "    func refresh()",
    "    private func matchesListedFile(",
    "    private func readVerifiedCheckpoint(",
    "    func delete(_ reference:",
    "    private func pruneIfNeeded(",
))

swift = r'''
import CryptoKit
import Darwin
import Foundation

nonisolated enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
    static func localized(_ key: String) -> String { key }
}
nonisolated enum CompleteStyleComponent: String {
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
    var lastArchiveIssue: String?
    private let fm = FileManager.default
    private let directory: URL
    private let maximumCheckpoints = 12
    private let maximumScannedFiles = 64
    private let maximumEncodedCheckpointBytes = 196 * 1024 * 1024
    private let maximumEagerVerificationBytes = 8 * 1024 * 1024
    private let maximumEagerRefreshBytes = 16 * 1024 * 1024
    private let maximumEagerRefreshCount = 16
    private var eligibleReferences: [EagleGuardianCheckpointReference] = []
    init(directory: URL) { self.directory = directory }
    func refreshPending() {}
    func testPruneAfterArchive(preserving id: String? = nil) {
        pruneIfNeeded(preserving: id)
    }
    var verifiedAcrossScan: Int { eligibleReferences.filter(\.verifiedAtRefresh).count }
    var verifiedBytesAcrossScan: Int64 {
        eligibleReferences.filter(\.verifiedAtRefresh).reduce(0) { $0 + $1.fileByteCount }
    }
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
let verifiedLarge = try EagleGuardianRecoveryCodec.readArchive(
    at: largeReference.url, expected: largeReference.fileStamp)
let verifiedSnapshot = verifiedLarge.snapshot
Fixture.require(verifiedSnapshot.passcodeFiles.count == 2 &&
                verifiedSnapshot.passcodeFiles.allSatisfy { $0.data.count <= 8 * 1024 * 1024 },
                "large point was not verified when selected")
Fixture.require(verifiedLarge.checkpoint.snapshotPayload.count > 8 * 1024 * 1024,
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
do { _ = try EagleGuardianRecoveryCodec.readArchive(
    at: smallReference.url, expected: smallReference.fileStamp) }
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
let manyRoot = Fixture.root.appendingPathComponent("many", isDirectory: true)
try FileManager.default.createDirectory(at: manyRoot, withIntermediateDirectories: true)
let manyStore = GuardianStore(directory: manyRoot)
var manyWritten: [URL] = []
for index in 0..<64 {
    let checkpoint = try Fixture.makeCheckpoint(
        id: UUID(), createdAt: base.addingTimeInterval(Double(index)),
        bytes: 1 * 1024 * 1024)
    manyWritten.append(try Fixture.write(
        checkpoint, modifiedAt: base.addingTimeInterval(Double(index)), directory: manyRoot))
}
manyStore.refresh()
Fixture.require(manyStore.checkpoints.count == 12 &&
                manyStore.additionalCheckpointCount == 52,
                "64 small points were not listed conservatively")
Fixture.require(manyStore.verifiedAcrossScan <= 16 &&
                manyStore.verifiedBytesAcrossScan <= 16 * 1024 * 1024,
                "refresh exceeded eager count or byte budget")
manyStore.testPruneAfterArchive()
Fixture.require(manyWritten.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
                "refresh/prune deleted an unverified point")
let tiedRoot = Fixture.root.appendingPathComponent("tied", isDirectory: true)
try FileManager.default.createDirectory(at: tiedRoot, withIntermediateDirectories: true)
let tiedStore = GuardianStore(directory: tiedRoot)
var tiedWritten: [URL] = []
for _ in 0..<13 {
    let point = try Fixture.makeCheckpoint(id: UUID(), createdAt: base, bytes: 32)
    tiedWritten.append(try Fixture.write(point, modifiedAt: base, directory: tiedRoot))
}
let protected = tiedWritten.min { $0.lastPathComponent < $1.lastPathComponent }!
tiedStore.testPruneAfterArchive(preserving: protected.lastPathComponent)
Fixture.require(FileManager.default.fileExists(atPath: protected.path) &&
                tiedStore.additionalCheckpointCount == 1,
                "equal publication times pruned the just-published point")
print("PASS: Guardian 12 large / 64 small references, bounded eager scan and sparse rejection, lazy verify, mutation/replacement, safe pruning")
'''

with tempfile.TemporaryDirectory(prefix="eagle-guardian-memory-bounds-") as directory:
    work = Path(directory)
    swift_path = work / "main.swift"
    swift_path.write_text(swift)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors",
        str(ROOT / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(swift_path), "-o", str(executable),
    ], check=True, timeout=120)
    subprocess.run([str(executable), str(work)], check=True, timeout=120)
