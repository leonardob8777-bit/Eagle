#!/usr/bin/env python3
"""Exercise production Guardian background readers with scratch archives and Pending."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    index = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[start:index]


blocks = "\n".join("nonisolated " + declaration(SOURCE, marker) for marker in (
    "enum EagleGuardianError:",
    "struct EagleGuardianManifestEntry:",
    "struct EagleGuardianCheckpoint:",
    "struct EagleGuardianCheckpointReference:",
    "struct EagleGuardianFileStamp:",
    "struct EagleGuardianPendingReference:",
    "enum EagleGuardianPendingStatus:",
    "enum EagleGuardianRestoreSource:",
    "struct EagleGuardianVerifiedRestore:",
    "enum EagleIntegrity {",
))
codec = "nonisolated " + declaration(SOURCE, "enum EagleGuardianRecoveryCodec {")
codec = codec.replace(
    declaration(codec, "    static var archiveDirectory: URL {"),
    "    static var archiveDirectory: URL { Fixture.archiveRoot }",
    1,
)
codec = codec.replace(
    declaration(codec, "    static var pendingURL: URL {"),
    "    static var pendingURL: URL { Fixture.pendingURL }",
    1,
)
codec = codec.replace(
    "static let maximumInlineCopyBytes = 196 * 1024 * 1024",
    "static let maximumInlineCopyBytes = 8 * 1024 * 1024",
    1,
)
codec = codec.replace("FileManager.default.temporaryDirectory", "Fixture.scratchRoot", 1)
codec = codec.replace(
    "            consumed += count",
    "            consumed += count\n            Fixture.cancelScratchAfterChunkIfNeeded()",
    1,
)
codec = codec.replace(
    "        return (data, stamp)",
    "        Fixture.truncateSourceAfterMapIfNeeded()\n        return (data, stamp)",
    1,
)
actor = declaration(SOURCE, "actor EagleGuardianIO {")
assert "maximumPendingBytes = 1_024 * 1_024 * 1_024" in codec
assert "maximumEagerPendingBytes = 8 * 1024 * 1024" in codec
assert "try Task.checkCancellation()" in codec
assert "Darwin.mmap(nil, expectedCount, PROT_READ, MAP_PRIVATE, scratch, 0)" in codec
assert "await EagleGuardianIO.shared.verify(source)" in SOURCE
assert "verificationToken == token" in SOURCE
assert "restoreCandidate = nil" in declaration(SOURCE, "struct EagleGuardianView: View {")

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
swift += blocks + "\n" + codec + "\n" + actor + "\n"
swift += r'''
nonisolated enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let pendingRoot = root.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
    static let pendingURL = pendingRoot.appendingPathComponent("PendingChange.plist")
    static let archiveRoot = root.appendingPathComponent("Guardian", isDirectory: true)
    static let scratchRoot = root.appendingPathComponent("scratch", isDirectory: true)
    nonisolated(unsafe) static var cancelScratch = false
    nonisolated(unsafe) static var truncateAfterMap = false

    static func cancelScratchAfterChunkIfNeeded() {
        guard cancelScratch else { return }
        cancelScratch = false
        withUnsafeCurrentTask { $0?.cancel() }
    }

    static func truncateSourceAfterMapIfNeeded() {
        guard truncateAfterMap else { return }
        truncateAfterMap = false
        let descriptor = Darwin.open(pendingURL.path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        if descriptor >= 0 { _ = Darwin.close(descriptor) }
    }

    static func require(_ okay: @autoclosure () -> Bool, _ message: String) {
        if !okay() { print("FAIL: \(message)"); exit(1) }
    }

    static func snapshot(bytes: Int = 32) -> CompleteStyleUndoSnapshot {
        let sizes = bytes > 8 * 1024 * 1024 ? [bytes / 2, bytes - bytes / 2] : [bytes]
        let files = sizes.enumerated().map { index, count in
            CompleteStyleFileSnapshot(
                path: "/var/mobile/Library/Caches/TelephonyUI-15/other-\(index).png",
                data: Data(repeating: UInt8(3 + index), count: count)
            )
        }
        return CompleteStyleUndoSnapshot(
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            previousActiveName: "before", previousActivePackID: nil,
            previousVisualPackID: nil, passcodeFiles: files,
            cardFile: nil, installedWallpaperPaths: [],
            changedComponents: ["passcode"]
        )
    }

    static func writePending(_ snapshot: CompleteStyleUndoSnapshot,
                             format: PropertyListSerialization.PropertyListFormat = .binary) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = format
        try encoder.encode(snapshot).write(to: pendingURL, options: .atomic)
    }

    @MainActor static func expectFailure(_ work: () async throws -> Void, _ message: String) async {
        do { try await work(); require(false, message) }
        catch { /* Explicit failure preserves the on-disk source. */ }
    }
}

@main struct Runner {
    static func main() async throws {
        try FileManager.default.createDirectory(
            at: Fixture.pendingRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: Fixture.archiveRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: Fixture.scratchRoot, withIntermediateDirectories: true)

        let absent = await EagleGuardianIO.shared.inspectPending(at: Fixture.pendingURL)
        if case .absent = absent {} else { Fixture.require(false, "missing Pending was not absent") }

        let small = Fixture.snapshot()
        try Fixture.writePending(small)
        let smallStatus = await EagleGuardianIO.shared.inspectPending(at: Fixture.pendingURL)
        guard case .present(let smallReference) = smallStatus else {
            Fixture.require(false, "binary Pending was not shown")
            return
        }
        let smallRestore = try await EagleGuardianIO.shared.verify(.pending(smallReference))
        Fixture.require(smallRestore.snapshot.passcodeFiles.first?.data == small.passcodeFiles.first?.data,
                        "binary Pending lost bytes")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "Pending verification deleted its source")

        try Data("corrupt pending".utf8).write(to: Fixture.pendingURL, options: .atomic)
        let corrupt = await EagleGuardianIO.shared.inspectPending(at: Fixture.pendingURL)
        if case .failure(let message) = corrupt {
            Fixture.require(!message.isEmpty, "corrupt Pending error was empty")
        } else { Fixture.require(false, "small corrupt Pending was hidden") }
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "corrupt Pending was deleted")

        try FileManager.default.removeItem(at: Fixture.pendingURL)
        let external = Fixture.root.appendingPathComponent("external.plist")
        try Fixture.writePending(small)
        try FileManager.default.copyItem(at: Fixture.pendingURL, to: external)
        try FileManager.default.removeItem(at: Fixture.pendingURL)
        try FileManager.default.createSymbolicLink(at: Fixture.pendingURL, withDestinationURL: external)
        let symlink = await EagleGuardianIO.shared.inspectPending(at: Fixture.pendingURL)
        if case .failure = symlink {} else { Fixture.require(false, "symlink Pending was accepted") }
        Fixture.require(FileManager.default.fileExists(atPath: external.path),
                        "symlink inspection modified external file")
        try FileManager.default.removeItem(at: Fixture.pendingURL)

        try Fixture.writePending(small)
        guard let listed = try EagleGuardianRecoveryCodec.pendingReference(at: Fixture.pendingURL) else {
            Fixture.require(false, "valid Pending lacked a reference")
            return
        }
        try Fixture.writePending(small)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verify(.pending(listed)) },
                                    "atomic replacement kept old Pending identity")
        guard let listedAgain = try EagleGuardianRecoveryCodec.pendingReference(at: Fixture.pendingURL) else {
            Fixture.require(false, "replacement Pending lacked a reference")
            return
        }
        let descriptor = Darwin.open(Fixture.pendingURL.path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        Fixture.require(descriptor >= 0, "could not mutate Pending in place")
        var byte: UInt8 = 99
        Fixture.require(Darwin.write(descriptor, &byte, 1) == 1,
                        "could not write Pending mutation")
        _ = Darwin.close(descriptor)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verify(.pending(listedAgain)) },
                                    "in-place mutation kept old Pending stamp")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "mutated Pending was deleted")

        let outside = EagleGuardianPendingReference(url: external, fileStamp: listed.fileStamp)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verify(.pending(outside)) },
                                    "Pending outside recovery directory was accepted")

        let xmlSnapshot = Fixture.snapshot(bytes: 9 * 1024 * 1024)
        try Fixture.writePending(xmlSnapshot, format: .xml)
        let attributes = try FileManager.default.attributesOfItem(atPath: Fixture.pendingURL.path)
        Fixture.require((attributes[.size] as? NSNumber)?.intValue ?? 0 > 8 * 1024 * 1024,
                        "XML fixture did not exceed eager Pending threshold")
        let xmlStatus = await EagleGuardianIO.shared.inspectPending(at: Fixture.pendingURL)
        guard case .present(let xmlReference) = xmlStatus else {
            Fixture.require(false, "large XML Pending was hidden")
            return
        }
        let xmlRestore = try await EagleGuardianIO.shared.verify(.pending(xmlReference))
        Fixture.require(xmlRestore.snapshot.passcodeFiles.count == 2 &&
                        xmlRestore.snapshot.passcodeFiles.allSatisfy { $0.data.count <= 8 * 1024 * 1024 },
                        "XML Pending could not re-encode and verify")
        let scratchAfterSuccess = try FileManager.default.contentsOfDirectory(atPath: Fixture.scratchRoot.path)
        Fixture.require(scratchAfterSuccess.isEmpty,
                        "successful mapping left a named scratch file")
        Fixture.cancelScratch = true
        let cancelCopy = Task { try await EagleGuardianIO.shared.verify(.pending(xmlReference)) }
        do {
            _ = try await cancelCopy.value
            Fixture.require(false, "cancelled scratch copy produced a restore")
        } catch is CancellationError {} catch {
            Fixture.require(false, "cancelled scratch copy had wrong error")
        }
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "scratch cancellation deleted Pending")
        let scratchAfterCancel = try FileManager.default.contentsOfDirectory(atPath: Fixture.scratchRoot.path)
        Fixture.require(scratchAfterCancel.isEmpty,
                        "cancelled scratch copy left a named file")
        Fixture.truncateAfterMap = true
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verify(.pending(xmlReference)) },
                                    "source mutation after scratch mapping was accepted")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "source mutation after map deleted Pending")
        let scratchAfterMutation = try FileManager.default.contentsOfDirectory(atPath: Fixture.scratchRoot.path)
        Fixture.require(scratchAfterMutation.isEmpty,
                        "source mutation after map left a named file")

        let checkpoint = try EagleGuardianRecoveryCodec.makeCheckpoint(
            from: xmlSnapshot, allowEmptyComponents: false)
        let archiveURL = Fixture.archiveRoot.appendingPathComponent(checkpoint.id.uuidString)
            .appendingPathExtension("guardian")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(checkpoint).write(to: archiveURL, options: .atomic)
        var archiveInfo = stat()
        Fixture.require(Darwin.lstat(archiveURL.path, &archiveInfo) == 0,
                        "could not stat large Guardian archive")
        let stamp = EagleGuardianFileStamp(info: archiveInfo)!
        let reference = EagleGuardianCheckpointReference(
            id: archiveURL.lastPathComponent, url: archiveURL, identity: stamp.identity,
            title: checkpoint.title, createdAt: checkpoint.createdAt,
            components: checkpoint.components, manifestCount: checkpoint.manifest.count,
            verifiedByteCount: Int64(checkpoint.verifiedByteCount),
            fileByteCount: stamp.byteCount,
            fileModifiedSeconds: stamp.modifiedSeconds,
            fileModifiedNanoseconds: stamp.modifiedNanoseconds,
            verifiedAtRefresh: false
        )
        let archiveRestore = try await EagleGuardianIO.shared.verify(.archive(reference))
        Fixture.require(archiveRestore.snapshot.passcodeFiles.count == 2,
                        "large Guardian archive failed actor verification")
        let cancelled = Task { () throws -> EagleGuardianVerifiedRestore in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await EagleGuardianIO.shared.verify(.archive(reference))
        }
        do {
            _ = try await cancelled.value
            Fixture.require(false, "cancelled actor verification produced a restore")
        } catch is CancellationError {} catch {
            Fixture.require(false, "cancelled actor verification had wrong error")
        }
        Fixture.require(FileManager.default.fileExists(atPath: archiveURL.path),
                        "cancellation deleted Guardian archive")
        print("PASS: Guardian async Pending binary/XML, corruption, symlink, replacement, mutation, cancellation and large archive")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-guardian-async-io-") as directory:
    work = Path(directory)
    swift_path = work / "Fixture.swift"
    swift_path.write_text(swift)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(ROOT / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(swift_path), "-o", str(executable),
    ], check=True, timeout=120)
    subprocess.run([str(executable), str(work)], check=True, timeout=120)
