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
    "struct EagleGuardianDiscardPreflight:",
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
assert "static let maximumInlineCopyBytes = 8 * 1024 * 1024" in codec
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
actor = actor.replace(
    "        guard renamed == 0 else { throw EagleGuardianError.unreadable }",
    "        guard renamed == 0 else { throw EagleGuardianError.unreadable }\n"
    "        Fixture.cancelArchiveAfterPublishIfNeeded()\n"
    "        Fixture.corruptArchiveAfterPublishIfNeeded(url)",
    1,
)
actor = actor.replace(
    "        guard sync(directory) else { throw EagleGuardianError.unreadable }",
    "        guard !Fixture.failDirectorySync && sync(directory) else { throw EagleGuardianError.unreadable }",
    1,
)
discard = declaration(SOURCE, "    func discardPendingRecovery(")
assert "maximumPendingBytes = 1_024 * 1_024 * 1_024" in codec
assert "maximumEagerPendingBytes = 8 * 1024 * 1024" in codec
assert "try Task.checkCancellation()" in codec
assert "Darwin.mmap(nil, expectedCount, PROT_READ, MAP_PRIVATE, scratch, 0)" in codec
assert "await EagleGuardianIO.shared.verify(source)" in SOURCE
assert "verificationToken == token" in SOURCE
assert "restoreCandidate = nil" in declaration(SOURCE, "struct EagleGuardianView: View {")
assert "discardPending(reference)" in SOURCE
assert "await EagleGuardianIO.shared.verifyDiscardPending(reference)" in SOURCE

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
swift += "@MainActor final class EagleStyleRecoveryStorage {\n"
swift += "    enum Record { case pendingChange }\n"
swift += "    static let shared = EagleStyleRecoveryStorage()\n"
swift += "    func url(for record: Record) throws -> URL { Fixture.pendingURL }\n}\n"
swift += "@MainActor final class GuardianDiscardHarness {\n    func refresh() {}\n"
swift += discard + "\n}\n"
swift += r'''
nonisolated enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let pendingRoot = root.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
    static let pendingURL = pendingRoot.appendingPathComponent("PendingChange.plist")
    static let archiveRoot = root.appendingPathComponent("Guardian", isDirectory: true)
    static let scratchRoot = root.appendingPathComponent("scratch", isDirectory: true)
    nonisolated(unsafe) static var cancelScratch = false
    nonisolated(unsafe) static var truncateAfterMap = false
    nonisolated(unsafe) static var cancelArchiveAfterPublish = false
    nonisolated(unsafe) static var corruptArchiveAfterPublish = false
    nonisolated(unsafe) static var failDirectorySync = false

    static func cancelArchiveAfterPublishIfNeeded() {
        guard cancelArchiveAfterPublish else { return }
        cancelArchiveAfterPublish = false
        withUnsafeCurrentTask { $0?.cancel() }
    }

    static func corruptArchiveAfterPublishIfNeeded(_ url: URL) {
        guard corruptArchiveAfterPublish else { return }
        corruptArchiveAfterPublish = false
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        var byte: UInt8 = 0x7f
        _ = Darwin.pwrite(descriptor, &byte, 1, 0)
        _ = Darwin.close(descriptor)
    }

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
        let firstPreflight = try await EagleGuardianIO.shared.verifyDiscardPending(smallReference)
        try Fixture.writePending(small)
        let discardHarness = GuardianDiscardHarness()
        await Fixture.expectFailure({ try discardHarness.discardPendingRecovery(
            smallReference, preflight: firstPreflight) },
                                    "stale Discard removed a replacement Pending")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "stale Discard deleted the new Pending generation")
        guard let freshDiscard = try EagleGuardianRecoveryCodec.pendingReference(at: Fixture.pendingURL) else {
            Fixture.require(false, "new Pending generation was not listed")
            return
        }
        let inPlacePreflight = try await EagleGuardianIO.shared.verifyDiscardPending(freshDiscard)
        let pendingFD = Darwin.open(Fixture.pendingURL.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        Fixture.require(pendingFD >= 0, "could not open Pending for in-place mutation")
        var extra: UInt8 = 88
        Fixture.require(Darwin.write(pendingFD, &extra, 1) == 1, "could not mutate Pending in place")
        _ = Darwin.close(pendingFD)
        await Fixture.expectFailure({ try discardHarness.discardPendingRecovery(
            freshDiscard, preflight: inPlacePreflight) },
                                    "in-place Pending mutation was discarded")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "in-place Pending mutation was deleted")

        try Fixture.writePending(small)
        let sameSizeFD = Darwin.open(Fixture.pendingURL.path, O_WRONLY | O_CLOEXEC)
        Fixture.require(sameSizeFD >= 0, "could not open Pending for fixed-size mutation")
        var fixedTime = [timeval(tv_sec: 1_800_000_000, tv_usec: 0),
                         timeval(tv_sec: 1_800_000_000, tv_usec: 0)]
        Fixture.require(Darwin.futimes(sameSizeFD, &fixedTime) == 0,
                        "could not fix Pending modification time")
        _ = Darwin.close(sameSizeFD)
        guard let sameSizeReference = try EagleGuardianRecoveryCodec.pendingReference(at: Fixture.pendingURL) else {
            Fixture.require(false, "same-size Pending was not listed")
            return
        }
        let sameSizePreflight = try await EagleGuardianIO.shared.verifyDiscardPending(sameSizeReference)
        try await Task.sleep(nanoseconds: 10_000_000)
        let rewriteFD = Darwin.open(Fixture.pendingURL.path, O_WRONLY | O_CLOEXEC)
        Fixture.require(rewriteFD >= 0, "could not reopen Pending for fixed-size mutation")
        var changedByte: UInt8 = 88
        Fixture.require(Darwin.pwrite(rewriteFD, &changedByte, 1, 0) == 1,
                        "could not rewrite Pending without changing size")
        Fixture.require(Darwin.futimes(rewriteFD, &fixedTime) == 0,
                        "could not restore Pending modification time")
        _ = Darwin.close(rewriteFD)
        var sameSizeInfo = stat()
        Fixture.require(Darwin.lstat(Fixture.pendingURL.path, &sameSizeInfo) == 0,
                        "same-size Pending disappeared")
        let changedStamp = EagleGuardianFileStamp(info: sameSizeInfo)!
        Fixture.require(changedStamp.identity == sameSizeReference.fileStamp.identity &&
                        changedStamp.byteCount == sameSizeReference.fileStamp.byteCount &&
                        changedStamp.modifiedSeconds == sameSizeReference.fileStamp.modifiedSeconds &&
                        changedStamp.modifiedNanoseconds == sameSizeReference.fileStamp.modifiedNanoseconds &&
                        changedStamp != sameSizeReference.fileStamp,
                        "fixed-size fixture did not isolate ctime change")
        await Fixture.expectFailure({ try discardHarness.discardPendingRecovery(
            sameSizeReference, preflight: sameSizePreflight) },
                                    "same-size Pending rewrite with restored mtime was discarded")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "same-size Pending rewrite was deleted")

        try Fixture.writePending(small)
        guard let guarded = try EagleGuardianRecoveryCodec.pendingReference(at: Fixture.pendingURL) else {
            Fixture.require(false, "guarded Pending was not listed")
            return
        }
        let lastURL = Fixture.pendingRoot.appendingPathComponent("LastChange.plist")
        let originalURL = Fixture.pendingRoot.appendingPathComponent("OriginalPasscode.plist")
        try Data("bad LastChange".utf8).write(to: lastURL, options: .atomic)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verifyDiscardPending(guarded) },
                                    "corrupt LastChange permitted Discard")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "corrupt LastChange deleted Pending")
        try FileManager.default.removeItem(at: lastURL)
        try Data("bad OriginalPasscode".utf8).write(to: originalURL, options: .atomic)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verifyDiscardPending(guarded) },
                                    "corrupt OriginalPasscode permitted Discard")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "corrupt OriginalPasscode deleted Pending")
        try FileManager.default.removeItem(at: originalURL)

        let absentCompanions = try await EagleGuardianIO.shared.verifyDiscardPending(guarded)
        let companionEncoder = PropertyListEncoder()
        companionEncoder.outputFormat = .binary
        try companionEncoder.encode(small).write(to: lastURL, options: .atomic)
        await Fixture.expectFailure({ try discardHarness.discardPendingRecovery(
            guarded, preflight: absentCompanions) },
                                    "new LastChange after preflight permitted Discard")
        let presentCompanion = try await EagleGuardianIO.shared.verifyDiscardPending(guarded)
        try FileManager.default.removeItem(at: lastURL)
        await Fixture.expectFailure({ try discardHarness.discardPendingRecovery(
            guarded, preflight: presentCompanion) },
                                    "removed LastChange after preflight permitted Discard")
        try companionEncoder.encode(small).write(to: lastURL, options: .atomic)
        let alteredCompanion = try await EagleGuardianIO.shared.verifyDiscardPending(guarded)
        let lastFD = Darwin.open(lastURL.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        Fixture.require(lastFD >= 0, "could not open LastChange for in-place mutation")
        Fixture.require(Darwin.write(lastFD, &extra, 1) == 1, "could not mutate LastChange in place")
        _ = Darwin.close(lastFD)
        await Fixture.expectFailure({ try discardHarness.discardPendingRecovery(
            guarded, preflight: alteredCompanion) },
                                    "mutated LastChange after preflight permitted Discard")
        Fixture.require(FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "changed companion deleted Pending")
        try FileManager.default.removeItem(at: lastURL)
        let finalPreflight = try await EagleGuardianIO.shared.verifyDiscardPending(guarded)
        try discardHarness.discardPendingRecovery(guarded, preflight: finalPreflight)
        Fixture.require(!FileManager.default.fileExists(atPath: Fixture.pendingURL.path),
                        "matching Pending generation was not discarded")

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
            fileChangedSeconds: stamp.changedSeconds,
            fileChangedNanoseconds: stamp.changedNanoseconds,
            verifiedAtRefresh: false
        )
        let archiveRestore = try await EagleGuardianIO.shared.verify(.archive(reference))
        Fixture.require(archiveRestore.snapshot.passcodeFiles.count == 2,
                        "large Guardian archive failed actor verification")
        let wrongExtension = Fixture.archiveRoot.appendingPathComponent(checkpoint.id.uuidString)
            .appendingPathExtension("plist")
        try encoder.encode(checkpoint).write(to: wrongExtension, options: .atomic)
        var wrongInfo = stat()
        Fixture.require(Darwin.lstat(wrongExtension.path, &wrongInfo) == 0,
                        "could not stat wrong-extension archive")
        let wrongStamp = EagleGuardianFileStamp(info: wrongInfo)!
        let wrongReference = EagleGuardianCheckpointReference(
            id: wrongExtension.lastPathComponent, url: wrongExtension,
            identity: wrongStamp.identity, title: reference.title,
            createdAt: reference.createdAt, components: reference.components,
            manifestCount: reference.manifestCount,
            verifiedByteCount: reference.verifiedByteCount,
            fileByteCount: wrongStamp.byteCount,
            fileModifiedSeconds: wrongStamp.modifiedSeconds,
            fileModifiedNanoseconds: wrongStamp.modifiedNanoseconds,
            fileChangedSeconds: wrongStamp.changedSeconds,
            fileChangedNanoseconds: wrongStamp.changedNanoseconds,
            verifiedAtRefresh: false
        )
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.verify(.archive(wrongReference)) },
                                    "wrong archive extension was accepted")
        Fixture.require(FileManager.default.fileExists(atPath: wrongExtension.path),
                        "wrong-extension rejection deleted source")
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

        var newSnapshot = Fixture.snapshot(bytes: 64)
        let transactionID = UUID()
        newSnapshot.transactionID = transactionID
        let archiveSnapshot = newSnapshot
        let firstID = UUID()
        let firstURL = Fixture.archiveRoot.appendingPathComponent(firstID.uuidString)
            .appendingPathExtension("guardian")
        let firstIdentity = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: firstURL, archiveID: firstID,
            maximumEncodedBytes: 196 * 1024 * 1024
        )
        Fixture.require(EagleOwnedFileIdentity(regularFileAt: firstURL) == firstIdentity,
                        "archive actor returned an unowned file")
        let firstRecord = try EagleGuardianRecoveryCodec.readArchive(at: firstURL)
        Fixture.require(firstRecord.checkpoint.id == firstID &&
                        firstRecord.snapshot.transactionID == transactionID,
                        "archive changed the Undo transaction or mismatched its filename")

        let staleStage = Fixture.archiveRoot.appendingPathComponent(
            ".archive-\(UUID().uuidString).tmp")
        let freshStage = Fixture.archiveRoot.appendingPathComponent(
            ".archive-\(UUID().uuidString).tmp")
        let stagedLink = Fixture.archiveRoot.appendingPathComponent(
            ".archive-\(UUID().uuidString).tmp")
        try Data("orphan".utf8).write(to: staleStage)
        try Data("active".utf8).write(to: freshStage)
        try FileManager.default.setAttributes([
            .modificationDate: Date(timeIntervalSinceNow: -120)
        ], ofItemAtPath: staleStage.path)
        try FileManager.default.createSymbolicLink(at: stagedLink, withDestinationURL: firstURL)
        await EagleGuardianIO.shared.cleanupStaleArchiveStages(in: Fixture.archiveRoot)
        Fixture.require(!FileManager.default.fileExists(atPath: staleStage.path) &&
                        FileManager.default.fileExists(atPath: freshStage.path) &&
                        (try? FileManager.default.destinationOfSymbolicLink(atPath: stagedLink.path)) != nil &&
                        FileManager.default.fileExists(atPath: firstURL.path),
                        "orphan cleanup removed a recent stage, symlink or valid archive")
        try FileManager.default.removeItem(at: stagedLink)

        let rejectedID = UUID()
        let rejectedURL = Fixture.archiveRoot.appendingPathComponent(rejectedID.uuidString)
            .appendingPathExtension("guardian")
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: rejectedURL, archiveID: rejectedID,
            maximumEncodedBytes: 1
        ) }, "oversized archive was published")
        Fixture.require(!FileManager.default.fileExists(atPath: rejectedURL.path) &&
                        FileManager.default.fileExists(atPath: firstURL.path),
                        "failed successor removed the previous archive")

        let syncFailureID = UUID()
        let syncFailureURL = Fixture.archiveRoot.appendingPathComponent(syncFailureID.uuidString)
            .appendingPathExtension("guardian")
        Fixture.failDirectorySync = true
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: syncFailureURL, archiveID: syncFailureID,
            maximumEncodedBytes: 196 * 1024 * 1024
        ) }, "archive accepted a failed directory sync")
        Fixture.failDirectorySync = false
        Fixture.require(FileManager.default.fileExists(atPath: firstURL.path) &&
                        FileManager.default.fileExists(atPath: syncFailureURL.path),
                        "failed sync removed an earlier or uncertain published point")

        let corruptID = UUID()
        let corruptURL = Fixture.archiveRoot.appendingPathComponent(corruptID.uuidString)
            .appendingPathExtension("guardian")
        Fixture.corruptArchiveAfterPublish = true
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: corruptURL, archiveID: corruptID,
            maximumEncodedBytes: 196 * 1024 * 1024
        ) }, "archive accepted altered bytes after publication")
        Fixture.require(FileManager.default.fileExists(atPath: firstURL.path) &&
                        FileManager.default.fileExists(atPath: corruptURL.path),
                        "failed readback erased a prior or uncertain point")
        await Fixture.expectFailure({ _ = try EagleGuardianRecoveryCodec.readArchive(at: corruptURL) },
                                    "corrupt uncertain archive was restorable")

        let outsideArchive = Fixture.root.appendingPathComponent("outside.guardian")
        try Data("keep".utf8).write(to: outsideArchive)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: outsideArchive, archiveID: UUID(),
            maximumEncodedBytes: 196 * 1024 * 1024
        ) }, "archive wrote outside Guardian")
        let outsidePreserved = try Data(contentsOf: outsideArchive) == Data("keep".utf8)
        Fixture.require(outsidePreserved,
                        "archive altered an outside file")

        let collisionID = UUID()
        let collisionURL = Fixture.archiveRoot.appendingPathComponent(collisionID.uuidString)
            .appendingPathExtension("guardian")
        try FileManager.default.createSymbolicLink(at: collisionURL, withDestinationURL: outsideArchive)
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: collisionURL, archiveID: collisionID,
            maximumEncodedBytes: 196 * 1024 * 1024
        ) }, "exclusive archive publication replaced a symlink")
        let outsideStillPreserved = try Data(contentsOf: outsideArchive) == Data("keep".utf8)
        Fixture.require(outsideStillPreserved &&
                        (try? FileManager.default.destinationOfSymbolicLink(atPath: collisionURL.path)) != nil,
                        "collision altered prior data")
        try FileManager.default.removeItem(at: collisionURL)

        let preCancelledID = UUID()
        let preCancelledURL = Fixture.archiveRoot.appendingPathComponent(preCancelledID.uuidString)
            .appendingPathExtension("guardian")
        let preCancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await EagleGuardianIO.shared.archive(
                archiveSnapshot, at: preCancelledURL, archiveID: preCancelledID,
                maximumEncodedBytes: 196 * 1024 * 1024
            )
        }
        do {
            _ = try await preCancelled.value
            Fixture.require(false, "cancelled archive published")
        } catch is CancellationError {} catch {
            Fixture.require(false, "cancelled archive had wrong error")
        }
        Fixture.require(!FileManager.default.fileExists(atPath: preCancelledURL.path),
                        "cancelled archive left a visible file")

        let postCancelledID = UUID()
        let postCancelledURL = Fixture.archiveRoot.appendingPathComponent(postCancelledID.uuidString)
            .appendingPathExtension("guardian")
        var postSnapshot = archiveSnapshot
        postSnapshot.transactionID = UUID()
        let postArchiveSnapshot = postSnapshot
        Fixture.cancelArchiveAfterPublish = true
        let postCancelled = Task {
            try await EagleGuardianIO.shared.archive(
                postArchiveSnapshot, at: postCancelledURL, archiveID: postCancelledID,
                maximumEncodedBytes: 196 * 1024 * 1024
            )
        }
        let published = try await postCancelled.value
        let postCancelledRecord = try EagleGuardianRecoveryCodec.readArchive(at: postCancelledURL)
        Fixture.require(EagleOwnedFileIdentity(regularFileAt: postCancelledURL) == published &&
                        postCancelledRecord.checkpoint.id == postCancelledID,
                        "cancellation after publication skipped verification")

        let concurrentIDs = (0..<3).map { _ in UUID() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in concurrentIDs {
                group.addTask {
                    let target = Fixture.archiveRoot.appendingPathComponent(id.uuidString)
                        .appendingPathExtension("guardian")
                    var concurrentSnapshot = archiveSnapshot
                    concurrentSnapshot.transactionID = id
                    _ = try await EagleGuardianIO.shared.archive(
                        concurrentSnapshot, at: target, archiveID: id,
                        maximumEncodedBytes: 196 * 1024 * 1024
                    )
                }
            }
            try await group.waitForAll()
        }
        for id in concurrentIDs {
            let target = Fixture.archiveRoot.appendingPathComponent(id.uuidString)
                .appendingPathExtension("guardian")
            let record = try EagleGuardianRecoveryCodec.readArchive(at: target)
            Fixture.require(record.checkpoint.id == id,
                            "concurrent archive publication mixed checkpoint IDs")
        }
        Fixture.require(FileManager.default.fileExists(atPath: firstURL.path),
                        "new archive attempts removed prior checkpoint")

        let successorID = UUID()
        let successorURL = Fixture.archiveRoot.appendingPathComponent(successorID.uuidString)
            .appendingPathExtension("guardian")
        _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: successorURL, archiveID: successorID,
            maximumEncodedBytes: 196 * 1024 * 1024
        )
        let successorRecord = try EagleGuardianRecoveryCodec.readArchive(at: successorURL)
        Fixture.require(!FileManager.default.fileExists(atPath: firstURL.path) &&
                        successorRecord.checkpoint.id == successorID,
                        "verified successor did not retire the prior same-transaction point")

        var mutablePrior = Fixture.snapshot(bytes: 64)
        mutablePrior.transactionID = UUID()
        let mutablePriorID = UUID()
        let mutablePriorURL = Fixture.archiveRoot.appendingPathComponent(mutablePriorID.uuidString)
            .appendingPathExtension("guardian")
        _ = try await EagleGuardianIO.shared.archive(
            mutablePrior, at: mutablePriorURL, archiveID: mutablePriorID,
            maximumEncodedBytes: 196 * 1024 * 1024
        )
        let mutation = Darwin.open(mutablePriorURL.path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        Fixture.require(mutation >= 0, "prior mutation fixture could not open")
        var altered: UInt8 = 0x55
        Fixture.require(Darwin.pwrite(mutation, &altered, 1, 0) == 1,
                        "prior mutation fixture could not write")
        _ = Darwin.close(mutation)
        let mutatedSuccessorID = UUID()
        let mutatedSuccessorURL = Fixture.archiveRoot.appendingPathComponent(mutatedSuccessorID.uuidString)
            .appendingPathExtension("guardian")
        _ = try await EagleGuardianIO.shared.archive(
            mutablePrior, at: mutatedSuccessorURL, archiveID: mutatedSuccessorID,
            maximumEncodedBytes: 196 * 1024 * 1024
        )
        Fixture.require(FileManager.default.fileExists(atPath: mutablePriorURL.path) &&
                        FileManager.default.fileExists(atPath: mutatedSuccessorURL.path),
                        "changed prior point was deleted after successor publication")

        var largeSnapshot = Fixture.snapshot(bytes: 9 * 1024 * 1024)
        largeSnapshot.transactionID = UUID()
        let largeID = UUID()
        let largeURL = Fixture.archiveRoot.appendingPathComponent(largeID.uuidString)
            .appendingPathExtension("guardian")
        let archiveStarted = Date()
        _ = try await EagleGuardianIO.shared.archive(
            largeSnapshot, at: largeURL, archiveID: largeID,
            maximumEncodedBytes: 196 * 1024 * 1024
        )
        let archiveSeconds = Date().timeIntervalSince(archiveStarted)
        let largeRecord = try EagleGuardianRecoveryCodec.readArchive(at: largeURL)
        Fixture.require(largeRecord.snapshot.passcodeFiles.count == 2 &&
                        largeRecord.checkpoint.id == largeID,
                        "large published point did not restore through private scratch mapping")
        print(String(format: "HOST SAMPLE: 9 MiB Guardian archive %.2f s; no iPhone latency claim",
                     archiveSeconds))

        let overQuota = Fixture.archiveRoot.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("guardian")
        let sparse = Darwin.open(overQuota.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
        Fixture.require(sparse >= 0 && Darwin.ftruncate(sparse, 2 * 1024 * 1024 * 1024) == 0,
                        "quota fixture could not stage sparse file")
        _ = Darwin.close(sparse)
        let quotaID = UUID()
        let quotaURL = Fixture.archiveRoot.appendingPathComponent(quotaID.uuidString)
            .appendingPathExtension("guardian")
        await Fixture.expectFailure({ _ = try await EagleGuardianIO.shared.archive(
            archiveSnapshot, at: quotaURL, archiveID: quotaID,
            maximumEncodedBytes: 196 * 1024 * 1024
        ) }, "archive exceeded the Guardian storage quota")
        Fixture.require(!FileManager.default.fileExists(atPath: quotaURL.path) &&
                        FileManager.default.fileExists(atPath: successorURL.path) &&
                        FileManager.default.fileExists(atPath: overQuota.path),
                        "quota failure removed earlier or oversized evidence")
        print("PASS: Guardian async Pending/Archive verification, archive ordering, exclusive publication, cancellation and concurrency")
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
