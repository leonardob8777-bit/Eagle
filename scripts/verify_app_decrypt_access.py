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
assert "EagleDecryptTemporaryExport.prepareLocations(" in view
assert "let workDir = locations.workDirectory.path" in view
assert "let stagedIPA = locations.stagedIPA.path" in view
assert "EagleDecryptTemporaryExport.publishIPA(" in view
assert "fm.moveItem(atPath: stagedIPA, toPath: ipaPath)" not in view
assert "EagleDecryptTemporaryExport.pruneOrphans(" not in view
assert "EagleDecryptTemporaryExport.pruneDeadSessions(" in view
assert "if let activeLocations {" in view
assert view.index("activeLocations = locations") > view.index(
    "EagleDecryptTemporaryExport.prepareLocations("
)

swift = r'''
import Combine
import Darwin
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
        if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "hold-lease" {
            let documents = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let support = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
            let marker = URL(fileURLWithPath: CommandLine.arguments[4])
            let paths = try EagleDecryptTemporaryExport.prepareLocations(
                documentsDirectory: documents,
                applicationSupportDirectory: support,
                temporaryDirectory: FileManager.default.temporaryDirectory
            )
            try FileManager.default.createDirectory(at: paths.workDirectory,
                                                    withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: paths.stagedIPA)
            let pathsText = paths.workDirectory.path + "\n" + paths.stagedIPA.path
            try Data(pathsText.utf8).write(to: marker, options: .atomic)
            Darwin.sleep(30)
            return
        }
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

        // Simulate the current route: work and provisional IPA stay in App
        // Support, while only the completed IPA enters shared Documents.
        let documents = work.appendingPathComponent("Container/Documents")
        let support = work.appendingPathComponent("Container/Library/Application Support")
        let fallbackTemp = work.appendingPathComponent("Container/tmp")
        try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        let paths = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: support,
            temporaryDirectory: fallbackTemp
        )
        precondition(paths.exportDirectory.path == documents.appendingPathComponent("Decrypted").path)
        precondition(paths.stagingDirectory.path == support.appendingPathComponent("EagleDecryptStaging").path)
        precondition(paths.workDirectory.path.hasPrefix(paths.stagingDirectory.path + "/"))
        precondition(paths.stagedIPA.path.hasPrefix(paths.stagingDirectory.path + "/"))
        precondition(!paths.workDirectory.path.hasPrefix(documents.path + "/"))
        precondition(!paths.stagedIPA.path.hasPrefix(documents.path + "/"))
        try fileManager.createDirectory(at: paths.exportDirectory, withIntermediateDirectories: true)
        let backupValues = try paths.stagingDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        precondition(backupValues.isExcludedFromBackup == true)
        let unleasedWork = paths.stagingDirectory.appendingPathComponent(
            ".tmp_\(oldSession.uuidString)-\(UUID().uuidString)")
        try fileManager.createDirectory(at: unleasedWork, withIntermediateDirectories: true)
        let marker = work.appendingPathComponent("child-export-paths")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["hold-lease", documents.path, support.path, marker.path]
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        for _ in 0..<50 {
            if fileManager.fileExists(atPath: marker.path) { break }
            usleep(100_000)
        }
        let childNames = try String(contentsOf: marker, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        precondition(childNames.count == 2)
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(
            in: paths.stagingDirectory
        ) == 0)
        precondition(childNames.allSatisfy { fileManager.fileExists(atPath: $0) })
        child.terminate()
        child.waitUntilExit()
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(
            in: paths.stagingDirectory
        ) == 2)
        precondition(childNames.allSatisfy { !fileManager.fileExists(atPath: $0) })
        precondition(fileManager.fileExists(atPath: unleasedWork.path))
        let fifoSource = paths.stagingDirectory.appendingPathComponent("SourceFIFO.ipa")
        precondition(fifoSource.path.withCString { Darwin.mkfifo($0, 0o600) } == 0)
        do {
            _ = try EagleDecryptTemporaryExport.publishIPA(
                from: fifoSource, documentsDirectory: documents, baseName: "FIFO"
            )
            preconditionFailure("FIFO source was accepted")
        } catch {}
        precondition(!fileManager.fileExists(
            atPath: paths.exportDirectory.appendingPathComponent("FIFO.ipa").path
        ))
        let linkedSource = paths.stagingDirectory.appendingPathComponent("LinkedSource.ipa")
        let linkedAlias = paths.stagingDirectory.appendingPathComponent("LinkedAlias.ipa")
        try Data([1, 2, 3]).write(to: linkedSource)
        try fileManager.linkItem(at: linkedSource, to: linkedAlias)
        do {
            _ = try EagleDecryptTemporaryExport.publishIPA(
                from: linkedSource, documentsDirectory: documents, baseName: "Linked"
            )
            preconditionFailure("hardlinked source was accepted")
        } catch {}
        precondition(fileManager.fileExists(atPath: linkedSource.path))
        precondition(fileManager.fileExists(atPath: linkedAlias.path))
        precondition(!fileManager.fileExists(
            atPath: paths.exportDirectory.appendingPathComponent("Linked.ipa").path
        ))
        let legacySharedWork = paths.exportDirectory.appendingPathComponent(
            ".tmp_\(oldSession.uuidString)-\(UUID().uuidString)")
        try fileManager.createDirectory(at: legacySharedWork, withIntermediateDirectories: true)

        let copiedApp = paths.workDirectory.appendingPathComponent("Demo.app")
        try EagleDecryptBundleStaging.copyBundle(from: source, to: copiedApp)
        let payload = paths.workDirectory.appendingPathComponent("Payload")
        try fileManager.createDirectory(at: payload, withIntermediateDirectories: true)
        let payloadApp = payload.appendingPathComponent("Demo.app")
        try fileManager.moveItem(at: copiedApp, to: payloadApp)
        try createZipArchive(
            fromDirectory: paths.workDirectory, to: paths.stagedIPA, log: { _ in }
        )
        var stagedInfo = stat()
        precondition(lstat(paths.stagedIPA.path, &stagedInfo) == 0)
        let finalIPA = try EagleDecryptTemporaryExport.publishIPA(
            from: paths.stagedIPA, documentsDirectory: documents, baseName: "Demo"
        )
        precondition(finalIPA.lastPathComponent == "Demo.ipa")
        var publishedInfo = stat()
        precondition(lstat(finalIPA.path, &publishedInfo) == 0)
        precondition(stagedInfo.st_dev == publishedInfo.st_dev)
        precondition(stagedInfo.st_ino == publishedInfo.st_ino)
        let finalData = try Data(contentsOf: finalIPA)
        let installedData = try Data(contentsOf: source.appendingPathComponent("Demo"))
        let copiedData = try Data(contentsOf: payloadApp.appendingPathComponent("Demo"))
        let archive = try ZipArchive(data: finalData, log: { _ in })
        guard let mainEntry = archive["Payload/Demo.app/Demo"] else {
            preconditionFailure("published IPA lost the main executable")
        }
        let archivedData = try archive.extract(mainEntry)
        precondition(archivedData == Data([1, 2, 3]))
        precondition(installedData == Data([1, 2, 3]))
        precondition(copiedData == Data([1, 2, 3]))
        precondition(!fileManager.fileExists(atPath: paths.stagedIPA.path))
        let collisionStaged = EagleDecryptTemporaryExport.stagedIPA(in: paths.stagingDirectory)
        try fileManager.copyItem(at: finalIPA, to: collisionStaged)
        let collisionIPA = try EagleDecryptTemporaryExport.publishIPA(
            from: collisionStaged, documentsDirectory: documents, baseName: "Demo"
        )
        precondition(collisionIPA.lastPathComponent.hasPrefix("Demo-"))
        precondition(collisionIPA.lastPathComponent.hasSuffix(".ipa"))
        let firstPublished = try Data(contentsOf: finalIPA)
        let secondPublished = try Data(contentsOf: collisionIPA)
        precondition(firstPublished == finalData)
        precondition(secondPublished == finalData)
        precondition(!fileManager.fileExists(atPath: collisionStaged.path))

        struct CopyInterrupted: Error {}
        let interruptedSource = paths.stagingDirectory.appendingPathComponent("Interrupted.ipa")
        let interruptedBytes = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try interruptedBytes.write(to: interruptedSource)
        do {
            _ = try EagleDecryptTemporaryExport.publishIPA(
                from: interruptedSource,
                documentsDirectory: documents,
                baseName: "Interrupted",
                forceCopyForTesting: true,
                afterCopiedChunk: { copied in
                    if copied >= 256 * 1024 { throw CopyInterrupted() }
                }
            )
            preconditionFailure("interrupted copy published an IPA")
        } catch is CopyInterrupted {}
        precondition(!fileManager.fileExists(
            atPath: paths.exportDirectory.appendingPathComponent("Interrupted.ipa").path
        ))
        let exportedNames = try fileManager.contentsOfDirectory(atPath: paths.exportDirectory.path)
        precondition(!exportedNames.contains { $0.hasPrefix(".export_") })
        let interruptedStillPrivate = try Data(contentsOf: interruptedSource)
        precondition(interruptedStillPrivate == interruptedBytes)

        let previousPrivate = paths.stagingDirectory.appendingPathComponent(
            ".tmp_\(oldSession.uuidString)-\(UUID().uuidString)")
        try fileManager.createDirectory(at: previousPrivate, withIntermediateDirectories: true)
        precondition(EagleDecryptTemporaryExport.pruneOrphans(in: paths.stagingDirectory) == 2)
        precondition(!fileManager.fileExists(atPath: previousPrivate.path))
        precondition(!fileManager.fileExists(atPath: unleasedWork.path))
        precondition(fileManager.fileExists(atPath: payloadApp.path))
        precondition(fileManager.fileExists(atPath: finalIPA.path))
        precondition(fileManager.fileExists(atPath: legacySharedWork.path))

        let unsafeSupport = work.appendingPathComponent("Unsafe/Library/Application Support")
        try fileManager.createDirectory(at: unsafeSupport, withIntermediateDirectories: true)
        let unsafeRoot = unsafeSupport.appendingPathComponent("EagleDecryptStaging")
        try fileManager.createSymbolicLink(at: unsafeRoot, withDestinationURL: outside)
        do {
            try EagleDecryptTemporaryExport.prepareStagingDirectory(unsafeRoot)
            preconditionFailure("symlinked private staging root was accepted")
        } catch {}
        let fallback = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: unsafeSupport,
            temporaryDirectory: fallbackTemp
        )
        precondition(fallback.stagingDirectory.path == fallbackTemp.appendingPathComponent("EagleDecryptStaging").path)
        var fallbackInfo = stat()
        precondition(lstat(fallback.stagingDirectory.path, &fallbackInfo) == 0)
        precondition((fallbackInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR))
        precondition(fallback.exportDirectory.path == paths.exportDirectory.path)
        precondition(fallback.workDirectory.path.hasPrefix(fallback.stagingDirectory.path + "/"))
        precondition(fallback.stagedIPA.path.hasPrefix(fallback.stagingDirectory.path + "/"))
        let fallbackPayload = fallback.workDirectory.appendingPathComponent("Payload")
        try fileManager.createDirectory(at: fallbackPayload, withIntermediateDirectories: true)
        try EagleDecryptBundleStaging.copyBundle(
            from: source, to: fallbackPayload.appendingPathComponent("Demo.app")
        )
        try createZipArchive(
            fromDirectory: fallback.workDirectory, to: fallback.stagedIPA, log: { _ in }
        )
        let fallbackFinal = try EagleDecryptTemporaryExport.publishIPA(
            from: fallback.stagedIPA,
            documentsDirectory: documents,
            baseName: "DemoFallback",
            forceCopyForTesting: true
        )
        precondition(fileManager.fileExists(atPath: fallback.stagedIPA.path))
        let fallbackArchive = try ZipArchive(data: Data(contentsOf: fallbackFinal), log: { _ in })
        guard let fallbackEntry = fallbackArchive["Payload/Demo.app/Demo"] else {
            preconditionFailure("fallback IPA lost the main executable")
        }
        let fallbackBinary = try fallbackArchive.extract(fallbackEntry)
        precondition(fallbackBinary == Data([1, 2, 3]))
        let absentSupportFallback = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: nil,
            temporaryDirectory: fallbackTemp
        )
        precondition(absentSupportFallback.stagingDirectory.path == fallback.stagingDirectory.path)
        let unsafeDestination = try fileManager.destinationOfSymbolicLink(atPath: unsafeRoot.path)
        precondition(unsafeDestination == outside.path)
        let remainingSentinel = try Data(contentsOf: sentinel)
        precondition(remainingSentinel == Data([9, 8, 7]))

        // A rehosted parent can make an apparently private Library path
        // resolve into Files-exposed Documents. It must use the safe temp path.
        let relinked = work.appendingPathComponent("Relinked")
        try fileManager.createDirectory(at: relinked, withIntermediateDirectories: true)
        let linkedLibrary = relinked.appendingPathComponent("Library")
        try fileManager.createSymbolicLink(at: linkedLibrary, withDestinationURL: documents)
        let linkedSupport = linkedLibrary.appendingPathComponent("Application Support")
        let rehostedFallback = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: linkedSupport,
            temporaryDirectory: fallbackTemp
        )
        precondition(rehostedFallback.stagingDirectory.path == fallback.stagingDirectory.path)

        // The system temp route must also fail closed if it resolves into Documents.
        let linkedTemp = relinked.appendingPathComponent("tmp")
        try fileManager.createSymbolicLink(at: linkedTemp, withDestinationURL: documents)
        do {
            _ = try EagleDecryptTemporaryExport.prepareLocations(
                documentsDirectory: documents,
                applicationSupportDirectory: nil,
                temporaryDirectory: linkedTemp
            )
            preconditionFailure("rehosted temporary staging inside Documents was accepted")
        } catch {}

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
        print("PASS: app decrypt gate, private staging, real ZIP publication and temporary cleanup")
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
        str(root / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
