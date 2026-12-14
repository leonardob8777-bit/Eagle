#!/usr/bin/env python3
"""Verify the app-decrypt view boundary and recording adapter without device operations."""
from pathlib import Path
from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency
import subprocess
import tempfile
import threading
import uuid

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
assert "if locations.leaseActive {" in view
assert "DispatchQueue.global(qos: .utility).async {" in view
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
    static func verifyPruneBounds(in work: URL, sentinel: URL) throws {
        let fm = FileManager.default
        let root = work.appendingPathComponent("BoundedPrune", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let session = UUID()
        let attempt = root.appendingPathComponent(
            ".tmp_\(session.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
        let lease = root.appendingPathComponent(".session_\(session.uuidString).lock")
        try fm.createDirectory(at: attempt, withIntermediateDirectories: true)
        try Data("EagleLeaseV1:2147483647\n".utf8).write(to: lease)
        for index in 0..<40 {
            try Data().write(to: root.appendingPathComponent("noise-\(index)"))
        }
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(
            in: root, maxDirectoryEntries: 16
        ) == 0)
        precondition(fm.fileExists(atPath: attempt.path) && fm.fileExists(atPath: lease.path))
        for index in 0..<40 {
            try fm.removeItem(at: root.appendingPathComponent("noise-\(index)"))
        }
        let largeFile = attempt.appendingPathComponent("SparseLargeFile")
        fm.createFile(atPath: largeFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: largeFile)
        handle.truncateFile(atOffset: 512 * 1024 * 1024)
        handle.closeFile()
        try fm.createSymbolicLink(at: attempt.appendingPathComponent("OutsideLink"),
                                  withDestinationURL: sentinel)
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(in: root) == 1)
        precondition(!fm.fileExists(atPath: attempt.path) && !fm.fileExists(atPath: lease.path))
        let firstSurvivor = try Data(contentsOf: sentinel)
        precondition(firstSurvivor == Data([9, 8, 7]))

        // A read error inside an orphan must keep its lease for a later retry.
        if Darwin.geteuid() != 0 {
            let blockedSession = UUID()
            let blockedAttempt = root.appendingPathComponent(
                ".tmp_\(blockedSession.uuidString)-\(UUID().uuidString)", isDirectory: true
            )
            let blockedLease = root.appendingPathComponent(
                ".session_\(blockedSession.uuidString).lock")
            let blockedChild = blockedAttempt.appendingPathComponent("NoRead", isDirectory: true)
            try fm.createDirectory(at: blockedChild, withIntermediateDirectories: true)
            try Data("EagleLeaseV1:2147483647\n".utf8).write(to: blockedLease)
            precondition(Darwin.chmod(blockedChild.path, 0) == 0)
            precondition(Darwin.open(blockedChild.path, O_RDONLY | O_DIRECTORY) == -1)
            precondition(errno == EACCES)
            precondition(EagleDecryptTemporaryExport.pruneDeadSessions(in: root) == 0)
            precondition(fm.fileExists(atPath: blockedAttempt.path))
            precondition(fm.fileExists(atPath: blockedLease.path))
            precondition(Darwin.chmod(blockedChild.path, 0o700) == 0)
            precondition(EagleDecryptTemporaryExport.pruneDeadSessions(in: root) == 1)
        }
        let deepSession = UUID()
        let deepAttempt = root.appendingPathComponent(
            ".tmp_\(deepSession.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
        let deepLease = root.appendingPathComponent(".session_\(deepSession.uuidString).lock")
        var child = deepAttempt
        for _ in 0..<65 { child.appendPathComponent("d", isDirectory: true) }
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("EagleLeaseV1:2147483647\n".utf8).write(to: deepLease)
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(in: root) == 0)
        precondition(fm.fileExists(atPath: deepAttempt.path) && fm.fileExists(atPath: deepLease.path))
        let secondSurvivor = try Data(contentsOf: sentinel)
        precondition(secondSurvivor == Data([9, 8, 7]))
    }

    static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "prune-race" {
            let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            for _ in 0..<300 {
                _ = EagleDecryptTemporaryExport.pruneDeadSessions(in: root)
            }
            return
        }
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
        try verifyPruneBounds(in: work, sentinel: sentinel)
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
        try fileManager.createSymbolicLink(
            at: oldWork.appendingPathComponent("OutsideLink"), withDestinationURL: outside
        )
        for kept in [activeWork, activeArchive, oldWork, oldArchive,
                     legacyWork, legacyArchive, ambiguousWork, finished, linkedWork] {
            precondition(fileManager.fileExists(atPath: kept.path))
        }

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
        precondition(paths.leaseActive)
        let unleasedSupport = work.appendingPathComponent(
            "UnleasedPrimary/Library/Application Support"
        )
        let unleasedPrimary = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: unleasedSupport,
            temporaryDirectory: fallbackTemp,
            holdLease: { _ in throw EagleDecryptTemporaryExport.LeaseUnavailable() }
        )
        precondition(unleasedPrimary.stagingDirectory.path ==
            unleasedSupport.appendingPathComponent("EagleDecryptStaging").path)
        precondition(!unleasedPrimary.leaseActive)
        let primaryEntries = try fileManager.contentsOfDirectory(
            atPath: unleasedPrimary.stagingDirectory.path
        )
        precondition(primaryEntries.allSatisfy { !$0.hasPrefix(".session_") })
        try fileManager.createDirectory(at: paths.exportDirectory, withIntermediateDirectories: true)
        let unleasedPrimaryPayload = unleasedPrimary.workDirectory.appendingPathComponent("Payload")
        try fileManager.createDirectory(at: unleasedPrimaryPayload,
                                        withIntermediateDirectories: true)
        try EagleDecryptBundleStaging.copyBundle(
            from: source, to: unleasedPrimaryPayload.appendingPathComponent("Demo.app")
        )
        try createZipArchive(
            fromDirectory: unleasedPrimary.workDirectory,
            to: unleasedPrimary.stagedIPA, log: { _ in }
        )
        let unleasedPrimaryIPA = try EagleDecryptTemporaryExport.publishIPA(
            from: unleasedPrimary.stagedIPA,
            documentsDirectory: documents,
            baseName: "DemoWithoutPrimaryLease"
        )
        let unleasedPrimaryArchive = try ZipArchive(
            data: Data(contentsOf: unleasedPrimaryIPA), log: { _ in }
        )
        precondition(unleasedPrimaryArchive["Payload/Demo.app/Demo"] != nil)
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
        let childWorkName = URL(fileURLWithPath: childNames[0]).lastPathComponent
        let childSessionText = String(childWorkName.dropFirst(".tmp_".count).prefix(36))
        precondition(UUID(uuidString: childSessionText) != nil)
        let childLease = paths.stagingDirectory.appendingPathComponent(
            ".session_\(childSessionText).lock"
        )
        let displacedLease = paths.stagingDirectory.appendingPathComponent(
            ".displaced_\(UUID().uuidString)"
        )
        try fileManager.moveItem(at: childLease, to: displacedLease)
        try Data("EagleLeaseV1:\(child.processIdentifier)\n".utf8).write(to: childLease)
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(
            in: paths.stagingDirectory
        ) == 0)
        precondition(childNames.allSatisfy { fileManager.fileExists(atPath: $0) })
        try fileManager.removeItem(at: childLease)
        try fileManager.moveItem(at: displacedLease, to: childLease)
        child.terminate()
        child.waitUntilExit()
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(
            in: paths.stagingDirectory
        ) == 2)
        precondition(childNames.allSatisfy { !fileManager.fileExists(atPath: $0) })
        precondition(fileManager.fileExists(atPath: unleasedWork.path))
        let survivor = try Data(contentsOf: sentinel)
        precondition(survivor == Data([9, 8, 7]))
        // Expected limit: an actor with write access to private staging can
        // forge a dead owner after displacing a live lease. Such an actor can
        // also delete staging contents directly; this is not a sandbox
        // boundary. Keep the reproduction so the limit stays explicit.
        let secondMarker = work.appendingPathComponent("second-child-export-paths")
        let secondChild = Process()
        secondChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        secondChild.arguments = ["hold-lease", documents.path, support.path,
                                 secondMarker.path]
        try secondChild.run()
        defer {
            if secondChild.isRunning { secondChild.terminate() }
            secondChild.waitUntilExit()
        }
        for _ in 0..<50 {
            if fileManager.fileExists(atPath: secondMarker.path) { break }
            usleep(100_000)
        }
        let secondNames = try String(contentsOf: secondMarker, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        precondition(secondNames.count == 2)
        let secondWork = URL(fileURLWithPath: secondNames[0]).lastPathComponent
        let secondSession = String(secondWork.dropFirst(".tmp_".count).prefix(36))
        let secondLease = paths.stagingDirectory.appendingPathComponent(
            ".session_\(secondSession).lock"
        )
        let secondDisplaced = paths.stagingDirectory.appendingPathComponent(
            ".displaced_\(UUID().uuidString)"
        )
        try fileManager.moveItem(at: secondLease, to: secondDisplaced)
        try Data("EagleLeaseV1:99999999\n".utf8).write(to: secondLease)
        precondition(EagleDecryptTemporaryExport.pruneDeadSessions(
            in: paths.stagingDirectory
        ) == 2)
        precondition(secondChild.isRunning)
        precondition(secondNames.allSatisfy { !fileManager.fileExists(atPath: $0) })
        print("KNOWN LIMIT: a private staging writer forged a dead PID and removed a live attempt")
        secondChild.terminate()
        secondChild.waitUntilExit()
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
        precondition(fileManager.fileExists(atPath: previousPrivate.path))
        precondition(fileManager.fileExists(atPath: unleasedWork.path))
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
        precondition(fallback.leaseActive)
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
        // iOS may purge tmp while the process still holds an FD to the old
        // lease. Recreate the same path and export without pruning it.
        try fileManager.removeItem(at: fallback.stagingDirectory)
        let recreatedFallback = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: unsafeSupport,
            temporaryDirectory: fallbackTemp
        )
        precondition(recreatedFallback.stagingDirectory.path == fallback.stagingDirectory.path)
        precondition(!recreatedFallback.leaseActive)
        let recreatedPayload = recreatedFallback.workDirectory.appendingPathComponent("Payload")
        try fileManager.createDirectory(at: recreatedPayload, withIntermediateDirectories: true)
        try EagleDecryptBundleStaging.copyBundle(
            from: source, to: recreatedPayload.appendingPathComponent("Demo.app")
        )
        try createZipArchive(
            fromDirectory: recreatedFallback.workDirectory,
            to: recreatedFallback.stagedIPA, log: { _ in }
        )
        let recreatedIPA = try EagleDecryptTemporaryExport.publishIPA(
            from: recreatedFallback.stagedIPA,
            documentsDirectory: documents, baseName: "DemoAfterTempPurge"
        )
        let recreatedArchive = try ZipArchive(
            data: Data(contentsOf: recreatedIPA), log: { _ in }
        )
        precondition(recreatedArchive["Payload/Demo.app/Demo"] != nil)
        let absentSupportFallback = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: nil,
            temporaryDirectory: fallbackTemp
        )
        precondition(absentSupportFallback.stagingDirectory.path == fallback.stagingDirectory.path)
        let unleasedTemp = work.appendingPathComponent("UnleasedFallback/tmp")
        let unleasedFallback = try EagleDecryptTemporaryExport.prepareLocations(
            documentsDirectory: documents,
            applicationSupportDirectory: unsafeSupport,
            temporaryDirectory: unleasedTemp,
            holdLease: { _ in throw EagleDecryptTemporaryExport.LeaseUnavailable() }
        )
        precondition(unleasedFallback.stagingDirectory.path ==
            unleasedTemp.appendingPathComponent("EagleDecryptStaging").path)
        precondition(!unleasedFallback.leaseActive)
        let fallbackEntries = try fileManager.contentsOfDirectory(
            atPath: unleasedFallback.stagingDirectory.path
        )
        precondition(fallbackEntries.allSatisfy { !$0.hasPrefix(".session_") })
        let unleasedPayload = unleasedFallback.workDirectory.appendingPathComponent("Payload")
        try fileManager.createDirectory(at: unleasedPayload, withIntermediateDirectories: true)
        try EagleDecryptBundleStaging.copyBundle(
            from: source, to: unleasedPayload.appendingPathComponent("Demo.app")
        )
        try createZipArchive(
            fromDirectory: unleasedFallback.workDirectory,
            to: unleasedFallback.stagedIPA, log: { _ in }
        )
        let unleasedIPA = try EagleDecryptTemporaryExport.publishIPA(
            from: unleasedFallback.stagedIPA,
            documentsDirectory: documents,
            baseName: "DemoWithoutLease"
        )
        let unleasedArchive = try ZipArchive(
            data: Data(contentsOf: unleasedIPA), log: { _ in }
        )
        precondition(unleasedArchive["Payload/Demo.app/Demo"] != nil)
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
    race_root = folder / "race"
    race_root.mkdir()
    outside = folder / "outside"
    outside.mkdir()
    sentinel = outside / "keep"
    sentinel.write_bytes(b"outside-must-survive")
    race_session = str(uuid.uuid4()).upper()
    target = race_root / (".tmp_" + race_session + "-" + str(uuid.uuid4()).upper())
    lease = race_root / (".session_" + race_session + ".lock")
    nested = target / "nested-link"
    started = threading.Event()
    stopped = threading.Event()

    def churn():
        while not stopped.is_set():
            try:
                lease.write_text("EagleLeaseV1:99999999\n")
            except FileNotFoundError:
                pass
            try:
                target.mkdir()
            except FileExistsError:
                pass
            try:
                nested.symlink_to(outside, target_is_directory=True)
            except (FileExistsError, FileNotFoundError):
                pass
            started.set()
            try:
                nested.unlink()
            except FileNotFoundError:
                pass
            try:
                target.rmdir()
            except (FileNotFoundError, OSError):
                pass

    adversary = threading.Thread(target=churn)
    adversary.start()
    try:
        assert started.wait(2)
        subprocess.run([str(binary), "prune-race", str(race_root)], check=True, timeout=20)
    finally:
        stopped.set()
        adversary.join(timeout=2)
    assert sentinel.read_bytes() == b"outside-must-survive"
    print("PASS: concurrent symlink churn remained inside opened staging directory")
