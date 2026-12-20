#!/usr/bin/env python3
"""Fault injection for production Collections passcode apply/restore methods."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("views/styles/CompleteStylesView.swift")).read_text().split("enum CompletePasscodeStyleEngine {", 1)[1]

def block(marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

swift = r'''
import Foundation
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
enum CompleteStyleEngineError: Error {
    case undoPreparationFailed(String), undoWriteFailed(String), passcodeUnavailable
    case passcodeVerificationFailed, passcodeTargetsIncomplete, incompletePasscode
    case passcodePackageTooLarge, passcodeSnapshotChanged
    case passcodeWriteFailed(String), passcodeOriginalBackupFailed, passcodeRecoveryUnverified
    case unsafeRecoveryTarget, passcodeOriginalMissingAfterChange, passcodeSafetyRecordFailed
}
struct CompleteStyleFileSnapshot { let path: String; let data: Data }
final class EagleStylePasscodeMutationJournal {
    struct Entry: Hashable { let path: String; let byteCount: Int }
    enum State { case absent, active, released([Entry]) }
    static let shared = EagleStylePasscodeMutationJournal()
    var state: State = .absent
    var failNextMark = false
    var marks = 0
    func load() throws -> State { state }
    func markActive() throws {
        if failNextMark {
            failNextMark = false
            throw CompleteStyleEngineError.passcodeSafetyRecordFailed
        }
        marks += 1
        state = .active
    }
    func matchesReleased(_ entries: [Entry], read: (String, Int) -> Data?) -> Bool { false }
    func validateReleasePayload(originals: [CompleteStyleFileSnapshot]) throws -> [Entry] { [] }
}
final class CompletePasscodeOriginalStore {
    static let shared = CompletePasscodeOriginalStore()
    func load() throws -> [CompleteStyleFileSnapshot]? { nil }
    func saveIfNeeded(_ files: [CompleteStyleFileSnapshot], requireDurableExisting: Bool) throws {}
}
struct EaglePasscodeWriteResult { let ok: Bool; let message: String }
struct EaglePasscodeFileAccess {
    let read: (String, Int) -> Data?
    let write: (String, Data) -> EaglePasscodeWriteResult
    static let live = EaglePasscodeFileAccess(
        read: { path, _ in EagleAccessManager.shared.files[path] },
        write: { path, data in
            let result = EagleAccessManager.shared.overwriteFile(target: path, data: data)
            return EaglePasscodeWriteResult(ok: result.ok, message: result.message)
        }
    )
}
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var files: [String: Data] = [:]
    var originals: [String: Data] = [:]
    var failOnce: String?
    var dropWrites = false
    var dropRecoveryFor: String?
    var corruptRecoveryFor: String?
    var writes = 0
    func logmsg(_ message: String) {}
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        writes += 1
        if failOnce == target {
            failOnce = nil
            files[target] = Data("partial overwrite".utf8)
            return (false, "injected partial failure")
        }
        if data == originals[target] && dropRecoveryFor == target {
            return (true, "accepted without recovery")
        }
        if data == originals[target] && corruptRecoveryFor == target {
            files[target] = Data("partial recovery".utf8)
            return (true, "accepted partial recovery")
        }
        if !dropWrites { files[target] = data }
        return (true, "ok")
    }
}
enum Engine {
    static let maximumPasscodeImageBytes = 8 * 1024 * 1024
    static var targets: [String: [String]] = [:]
    static func basePath() -> String? { "/fake-cache" }
    static func targetPaths(in: String) -> [String: [String]] { targets }
    static func hasAllDigits(_ targets: [String: [String]]) -> Bool {
        (0...9).allSatisfy { !(targets[String($0)] ?? []).isEmpty }
    }
    static func read(_ path: String, maximumSize: Int) -> Data? { EagleAccessManager.shared.files[path] }
'''
swift += "\n".join(block(marker) for marker in [
    "static func restoreSnapshot(", "private static func rearmReleasedOriginalsIfNeeded(",
    "static func apply(", "private static func rollback(",
]) + "\n}\n"
swift += r'''
func mustThrow(_ action: () throws -> Void) {
    do { try action(); fatalError("Expected failure") } catch {}
}
func expectRecoveryUnverified(_ action: () throws -> Void) {
    do {
        try action()
        fatalError("Expected unverified recovery")
    } catch CompleteStyleEngineError.passcodeRecoveryUnverified {
        return
    } catch {
        fatalError("Wrong recovery error: \(error)")
    }
}
func expectSnapshotChanged(_ action: () throws -> Void) {
    do {
        try action()
        fatalError("Expected stale passcode snapshot")
    } catch CompleteStyleEngineError.passcodeSnapshotChanged {
        return
    } catch {
        fatalError("Wrong stale snapshot error: \(error)")
    }
}
func expectSafetyRecordFailure(_ action: () throws -> Void) {
    do {
        try action()
        fatalError("Expected blocked mutation without journal")
    } catch CompleteStyleEngineError.passcodeSafetyRecordFailed {
        return
    } catch {
        fatalError("Wrong journal failure: \(error)")
    }
}
let native = EagleAccessManager.shared
var original: [String: Data] = [:]
var images: [String: Data] = [:]
for digit in 0...9 {
    let path = "/fake-cache/other-2-\(digit)--dark.png"
    Engine.targets[String(digit)] = [path]
    original[path] = Data("original-\(digit)".utf8)
    images[String(digit)] = Data("theme-\(digit)".utf8)
}
let snapshots = original.map { CompleteStyleFileSnapshot(path: $0.key, data: $0.value) }
native.files = original
native.originals = original
if let scenario = CommandLine.arguments.dropFirst().first {
    let path = Engine.targets["5"]!.first!
    let emptyOriginal = snapshots.map { CompleteStyleFileSnapshot(path: $0.path, data: $0.path == path ? Data() : $0.data) }
    switch scenario {
    case "empty-image":
        var invalid = images; invalid["5"] = Data()
        mustThrow { _ = try Engine.apply(images: invalid, rollbackFiles: snapshots) }
    case "oversize-image":
        var invalid = images
        invalid["5"] = Data(repeating: 1, count: Engine.maximumPasscodeImageBytes + 1)
        do {
            _ = try Engine.apply(images: invalid, rollbackFiles: snapshots)
            fatalError("Accepted oversized passcode image")
        } catch CompleteStyleEngineError.passcodePackageTooLarge {}
    case "empty-original":
        mustThrow { _ = try Engine.apply(images: images, rollbackFiles: emptyOriginal) }
    case "duplicate-original":
        mustThrow { _ = try Engine.apply(images: images, rollbackFiles: snapshots + [snapshots[0]]) }
    case "missing-original":
        mustThrow { _ = try Engine.apply(images: images, rollbackFiles: snapshots.filter { $0.path != path }) }
    case "empty-restore":
        mustThrow { _ = try Engine.restoreSnapshot(emptyOriginal) }
    case "changed-after-snapshot":
        let external = Data("external change".utf8)
        native.files[path] = external
        expectSnapshotChanged { _ = try Engine.apply(images: images, rollbackFiles: snapshots) }
        precondition(native.writes == 0 && native.files[path] == external,
                     "Stale snapshot reached a native write or replaced the external change")
        print("PASS: changed-after-snapshot rejected before any write")
        exit(0)
    case "new-variant-after-snapshot":
        let variant = "/fake-cache/key-5@3x.png"
        Engine.targets["5"]!.append(variant)
        native.files[variant] = Data("new variant".utf8)
        expectSnapshotChanged { _ = try Engine.apply(images: images, rollbackFiles: snapshots) }
        precondition(native.writes == 0 && native.files[variant] != nil,
                     "Late cache variant reached a native write")
        print("PASS: new-variant-after-snapshot rejected before any write")
        exit(0)
    case "journal-failure":
        EagleStylePasscodeMutationJournal.shared.failNextMark = true
        expectSafetyRecordFailure { _ = try Engine.apply(images: images, rollbackFiles: snapshots) }
        precondition(native.writes == 0 && native.files == original,
                     "Apply wrote a digit after the mutation journal failed")
        print("PASS: journal-failure rejected before any write")
        exit(0)
    case "restore-journal-failure":
        EagleStylePasscodeMutationJournal.shared.failNextMark = true
        expectSafetyRecordFailure { _ = try Engine.restoreSnapshot(snapshots) }
        precondition(native.writes == 0 && native.files == original,
                     "Restore wrote a digit after the mutation journal failed")
        print("PASS: restore-journal-failure rejected before any write")
        exit(0)
    case "unsafe-restore-target":
        mustThrow { _ = try Engine.restoreSnapshot(
            snapshots + [CompleteStyleFileSnapshot(path: "/outside/digit.png", data: Data("x".utf8))]
        ) }
        precondition(native.writes == 0 && native.files == original,
                     "Unlisted Restore target reached a native write")
        print("PASS: unsafe-restore-target rejected before any write")
        exit(0)
    default: fatalError("Unknown scenario")
    }
    precondition(native.writes == 0 && native.files == original, "Invalid input reached a native write")
    print("PASS: \(scenario) rejected before any write")
    exit(0)
}
let applied = try Engine.apply(images: images, rollbackFiles: snapshots)
precondition(applied == 10)
for digit in 0...9 { precondition(native.files[Engine.targets[String(digit)]!.first!] == images[String(digit)]) }
let restored = try Engine.restoreSnapshot(snapshots)
precondition(restored == 10 && native.files == original)
// Every attempted target, including a partially failed write, must be restored.
for digit in 0...9 {
    native.files = original
    native.failOnce = Engine.targets[String(digit)]!.first!
    mustThrow { _ = try Engine.apply(images: images, rollbackFiles: snapshots) }
    precondition(native.files == original, "Partial write escaped rollback at \(digit)")
}
// A writer may accept the recovery write without changing any bytes, or may
// write only part of the original. Neither may be reported as restored.
let failedPath = Engine.targets["5"]!.first!
native.files = original
native.failOnce = failedPath
native.dropRecoveryFor = failedPath
expectRecoveryUnverified { _ = try Engine.apply(images: images, rollbackFiles: snapshots) }
precondition(native.files[failedPath] != original[failedPath], "No-op recovery fixture did not exercise the mismatch")
precondition(native.files.filter { $0.key != failedPath } == original.filter { $0.key != failedPath },
             "Other attempted digits were not recovered after one rollback failure")
native.dropRecoveryFor = nil
native.files = original
native.failOnce = failedPath
native.corruptRecoveryFor = failedPath
expectRecoveryUnverified { _ = try Engine.apply(images: images, rollbackFiles: snapshots) }
precondition(native.files[failedPath] == Data("partial recovery".utf8),
             "Partial recovery fixture did not exercise the mismatch")
native.corruptRecoveryFor = nil
native.files = original
let missingPath = Engine.targets["5"]!.first!
mustThrow { _ = try Engine.apply(images: images, rollbackFiles: snapshots.filter { $0.path != missingPath }) }
precondition(native.files == original)
let before = native.writes
mustThrow { _ = try Engine.apply(images: [:], rollbackFiles: snapshots) }
precondition(native.writes == before)
_ = try Engine.apply(images: images, rollbackFiles: snapshots)
native.dropWrites = true
mustThrow { _ = try Engine.restoreSnapshot(snapshots) }
native.dropWrites = false
_ = try Engine.restoreSnapshot(snapshots)
precondition(native.files == original)
print("PASS: Collections applies all digits; successful rollback verified; no-op/partial recovery reported unverified; missing originals stop writes; Restore rejects silent failures")
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-transaction-") as directory:
    directory = Path(directory)
    code = directory / "main.swift"
    code.write_text(swift)
    binary = directory / "verify"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(code), "-o", str(binary)], check=True)
    cases = [sys.argv[1:]] if len(sys.argv) > 1 else [
        [], ["duplicate-original"], ["changed-after-snapshot"],
        ["new-variant-after-snapshot"], ["journal-failure"],
        ["restore-journal-failure"], ["unsafe-restore-target"],
    ]
    for case in cases:
        subprocess.run([str(binary), *case], check=True)
