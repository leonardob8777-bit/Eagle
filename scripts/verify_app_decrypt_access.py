#!/usr/bin/env python3
"""Verify the app-decrypt view boundary and recording adapter without device operations."""
from pathlib import Path
from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/DecryptView.swift")).read_text()
require_no_manager_dependency(view)
for symbol in (
    "set_log_callback", "find_process_pid", "is_encrypted(",
    "is_encrypted_path", "launch_app(", "decrypt_binary_pid",
):
    assert symbol not in view, symbol
assert "DecryptView(access: .legacy(manager: mgr))" in (
    root / app_source_path("views/tweaks/TweaksView.swift")
).read_text()
assert "guard access.decryptStagedBinary(at: mainBinary, pid: pid) == 0" in view

swift = r'''
import Combine
import Foundation

final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    @Published var dsready = false
    var messages: [String] = []
    func logmsg(_ message: String) { messages.append(message) }
}

func set_log_callback(_ callback: (@convention(c) (UnsafePointer<CChar>?) -> Void)?) {}
func find_process_pid(_ name: String) -> pid_t { 0 }
func is_encrypted(_ path: String, _ executable: String) -> Int32 { 0 }
func is_encrypted_path(_ path: String) -> Int32 { 0 }
func launch_app(_ bundleID: String) -> Int32 { 0 }
func decrypt_binary_pid(_ path: String, _ pid: pid_t, _ output: String) -> Int32 { 0 }

@main struct Checks {
    static func main() throws {
        var gate = EagleDecryptResumeGate()
        let firstAttempt = gate.begin()
        precondition(!gate.consume(expected: UUID()))
        precondition(gate.consume(expected: firstAttempt))
        precondition(!gate.consume(expected: firstAttempt))
        let secondAttempt = gate.begin()
        precondition(!gate.consume(expected: firstAttempt))
        precondition(gate.consume(expected: secondAttempt))

        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("eagle-decrypt-staging-" + UUID().uuidString)
        defer { try? fileManager.removeItem(at: work) }
        let source = work.appendingPathComponent("Source.app")
        let nested = source.appendingPathComponent("Frameworks/Demo.framework")
        try fileManager.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: source.appendingPathComponent("Demo"))
        try Data([4, 5]).write(to: nested.appendingPathComponent("Demo"))
        let staged = work.appendingPathComponent("Staged.app")
        try EagleDecryptBundleStaging.copyBundle(from: source, to: staged)
        let mainCopy = try Data(contentsOf: staged.appendingPathComponent("Demo"))
        let frameworkCopy = try Data(contentsOf: staged.appendingPathComponent("Frameworks/Demo.framework/Demo"))
        precondition(mainCopy == Data([1, 2, 3]))
        precondition(frameworkCopy == Data([4, 5]))
        do {
            try EagleDecryptBundleStaging.copyBundle(from: work.appendingPathComponent("Absent.app"),
                                                     to: work.appendingPathComponent("Incomplete.app"))
            preconditionFailure("missing source was accepted")
        } catch {}
        let outside = work.appendingPathComponent("Outside")
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        let sentinel = outside.appendingPathComponent("Sentinel")
        try Data([9, 8, 7]).write(to: sentinel)
        let linked = work.appendingPathComponent("Linked.app")
        try fileManager.createDirectory(at: linked, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: linked.appendingPathComponent("Frameworks"),
                                           withDestinationURL: outside)
        do {
            try EagleDecryptBundleStaging.copyBundle(from: linked,
                                                     to: work.appendingPathComponent("LinkedStaged.app"))
            preconditionFailure("symlink to outside staging was accepted")
        } catch {}
        let untouched = try Data(contentsOf: sentinel)
        precondition(untouched == Data([9, 8, 7]))
        let linkedBinary = work.appendingPathComponent("LinkedBinary.app")
        try fileManager.createDirectory(at: linkedBinary, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: linkedBinary.appendingPathComponent("Demo"),
                                           withDestinationURL: sentinel)
        do {
            try EagleDecryptBundleStaging.copyBundle(from: linkedBinary,
                                                     to: work.appendingPathComponent("LinkedBinaryStaged.app"))
            preconditionFailure("linked main binary was accepted")
        } catch {}
        let stillUntouched = try Data(contentsOf: sentinel)
        precondition(stillUntouched == Data([9, 8, 7]))

        let exports = work.appendingPathComponent("Decrypted")
        try fileManager.createDirectory(at: exports, withIntermediateDirectories: true)
        let activeWork = EagleDecryptTemporaryExport.workDirectory(in: exports)
        let activeArchive = EagleDecryptTemporaryExport.stagedIPA(in: exports)
        let oldSession = UUID()
        let oldWork = exports.appendingPathComponent(
            ".tmp_\(oldSession.uuidString)-\(UUID().uuidString)")
        let oldArchive = exports.appendingPathComponent(
            ".export_\(oldSession.uuidString)-\(UUID().uuidString).ipa")
        let legacyWork = exports.appendingPathComponent(".tmp_\(UUID().uuidString)")
        let legacyArchive = exports.appendingPathComponent(".export_\(UUID().uuidString).ipa")
        let ambiguousWork = exports.appendingPathComponent(".tmp_com.example.app")
        for directory in [activeWork, oldWork, legacyWork, ambiguousWork] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let finished = exports.appendingPathComponent("Demo.ipa")
        for file in [activeArchive, oldArchive, legacyArchive, finished] {
            try Data([7]).write(to: file)
        }
        let linkedWork = exports.appendingPathComponent(".tmp_\(UUID().uuidString)")
        try fileManager.createSymbolicLink(at: linkedWork, withDestinationURL: outside)
        precondition(EagleDecryptTemporaryExport.pruneOrphans(in: exports) == 4)
        for removed in [oldWork, oldArchive, legacyWork, legacyArchive] {
            precondition(!fileManager.fileExists(atPath: removed.path))
        }
        for kept in [activeWork, activeArchive, ambiguousWork, finished, linkedWork] {
            precondition(fileManager.fileExists(atPath: kept.path))
        }
        precondition(EagleDecryptTemporaryExport.pruneOrphans(in: exports) == 0)

        let manager = EagleAccessManager()
        var calls: [String] = []
        let access = EagleAppDecryptAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            engineReady: { manager.dsready },
            log: { calls.append("log:" + $0) },
            installLogCallback: { calls.append("callback") },
            processID: { calls.append("pid:" + $0); return 41 },
            encryptionStatus: { calls.append("app:\($0):\($1)"); return 1 },
            pathEncryptionStatus: { calls.append("binary:" + $0); return -1 },
            launchApplication: { calls.append("launch:" + $0); return 3 },
            decryptBinary: { calls.append("decrypt:\($0):\($1):\($2)"); return 7 }
        )
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(!access.isSandboxReady && !access.isEngineReady)
        manager.sbxready = true
        manager.dsready = true
        precondition(access.isSandboxReady && access.isEngineReady)
        access.startLogging()
        access.record("saved")
        precondition(access.pid(for: "Demo") == 41)
        precondition(access.encryption(of: "/Apps/Demo.app", executable: "Demo") == 1)
        precondition(access.encryption(of: "/Apps/Demo.app/Frameworks/F") == -1)
        precondition(access.launch("com.example.demo") == 3)
        precondition(access.decrypt("/input", pid: 41, to: "/output") == 7)
        let stagedBinary = staged.appendingPathComponent("Demo").path
        precondition(access.decryptStagedBinary(at: stagedBinary, pid: 41) == 7)
        precondition(calls == [
            "callback", "log:saved", "pid:Demo", "app:/Apps/Demo.app:Demo",
            "binary:/Apps/Demo.app/Frameworks/F", "launch:com.example.demo",
            "decrypt:/input:41:/output",
            "decrypt:" + stagedBinary + ":41:" + stagedBinary,
        ])
        let legacy = EagleAppDecryptAccess.legacy(manager: manager)
        precondition(legacy.objectWillChange === manager.objectWillChange)
        precondition(legacy.isSandboxReady && legacy.isEngineReady)
        legacy.record("legacy")
        precondition(manager.messages == ["legacy"])
        print("PASS: app decrypt gate, bundle staging, staged-main forwarding and temporary cleanup")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-app-decrypt-access-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Apps/EagleAppDecryptAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
