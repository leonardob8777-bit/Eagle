#!/usr/bin/env python3
"""Exercise the real kernelcache staging helper without a kernel exploit."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/funcs/fetchkcache.swift"
ADAPTER = ROOT / "EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift"
LABORATORY = ROOT / "EagleSources/views/app/settings/LaboratoryToolsView.swift"


def main() -> None:
    source = SOURCE.read_text()
    marker = "nonisolated enum EagleKernelCachePublication"
    helper = declaration(source, marker)
    assert source.count(helper) == 1
    capture = declaration(ADAPTER.read_text(), "func captureKernelCache(validatePublished:")
    assert "EagleKernelCachePublication.publishWithReceipt(" in capture
    assert "beforePublish: {" in capture
    assert capture.index("capturePreflightStatus(at: outpath)") < capture.index("vn_fileredirect(")
    assert "case .blockedBackup:" in capture and "return .recoveryRequired" in capture
    assert "case .blockedPath:" in capture and "return .failed" in capture
    assert capture.index("vn_fileredirect(") < capture.index("parkExistingForCapture(at: outpath)")
    assert helper.index("writeStaged(descriptor)") < helper.index("beforePublish()")
    assert capture.index("}()") < capture.index("EagleKernelCachePublication.finishCapture(")
    assert "validatePublished: validatePublished" in capture
    assert "case .uncertainParked, .uncertainUnparked: return false" in capture
    assert helper.index("guard validatePublished()") < helper.index("discardParkedBackup(for: destinationPath")
    assert "if case .parked(let identity) = parking" in helper
    assert "unlink(outpath)" not in capture and "O_TRUNC" not in capture
    assert helper.count("Darwin.renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL))") == 2
    assert "defer { vn_fileunredirect(ogvn, ogvd) }" in capture
    assert "defer { close(src) }" in capture
    laboratory = LABORATORY.read_text()
    assert "EagleKernelCachePublication.removeStoredCaches(at: kernelcacheDocPath)" in laboratory
    assert "EagleKernelCachePublication.removeExactFile(at: path)" in laboratory
    assert "eagle_clear_cached_kernelcache_preferences()" in laboratory
    fetching_branch = declaration(laboratory, "if !mgr.hasOffsets {")
    assert "Button(role: .destructive)" not in fetching_branch
    assert laboratory.index("Button(role: .destructive)") > laboratory.index(fetching_branch) + len(fetching_branch)

    fixture = r'''
import Darwin
import Foundation

/* ACTUAL_HELPER */

@main struct Checks {
    static let valid = Data([0x30, 0x84, 0, 0, 0, 4, 0xde, 0xad, 0xbe, 0xef])

    static func bytes(at url: URL) -> Data { try! Data(contentsOf: url) }

    static func write(_ bytes: Data, to descriptor: Int32) -> Int? {
        let written = bytes.withUnsafeBytes {
            Darwin.write(descriptor, $0.baseAddress, bytes.count)
        }
        return written == bytes.count ? bytes.count : nil
    }

    static func noStagingFiles(in root: URL) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        precondition(!names.contains(where: { $0.contains(".eagle-staging-") }),
                     "A failed capture left a staging file")
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let target = root.appendingPathComponent("kernelcache")
        let backup = URL(fileURLWithPath: EagleKernelCachePublication.backupPath(for: target.path))
        let previous = Data([0x30, 0x84, 0, 0, 0, 4, 0xca, 0xfe, 0xba, 0xbe])
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: ""))
        precondition(EagleKernelCachePublication.preflightCapturePaths(at: target.path))
        precondition(EagleKernelCachePublication.capturePreflightStatus(at: target.path) == .permitted)
        try previous.write(to: target)
        precondition(EagleKernelCachePublication.preflightCapturePaths(at: target.path))
        precondition(bytes(at: target) == previous,
                     "Capture preflight changed the active cache")
        precondition(EagleKernelCachePublication.parkExisting(at: target.path))
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: target.path),
                     "A stranded backup was admitted before vnode redirect")
        precondition(EagleKernelCachePublication.capturePreflightStatus(at: target.path) == .blockedBackup,
                     "A retry lost the recovery-required state of a parked backup")
        precondition(!FileManager.default.fileExists(atPath: target.path),
                     "A failed new fetch could expose the previous active cache")
        precondition(bytes(at: backup) == previous)

        let invalidActive = root.appendingPathComponent("invalid-active")
        try FileManager.default.createDirectory(at: invalidActive, withIntermediateDirectories: false)
        precondition(EagleKernelCachePublication.capturePreflightStatus(at: invalidActive.path) == .blockedPath,
                     "An invalid active path was mistaken for a recoverable backup")

        precondition(!EagleKernelCachePublication.publish(to: target.path) { descriptor in
            _ = write(valid.prefix(6), to: descriptor)
            return nil // Inject a source read or destination write failure.
        })
        precondition(!FileManager.default.fileExists(atPath: target.path))
        precondition(bytes(at: backup) == previous)
        try noStagingFiles(in: root)

        precondition(!EagleKernelCachePublication.publish(to: target.path) { descriptor in
            _ = write(valid, to: descriptor)
            return valid.count + 1 // A short write must not be published.
        })
        precondition(!FileManager.default.fileExists(atPath: target.path))
        precondition(bytes(at: backup) == previous)
        try noStagingFiles(in: root)

        precondition(!EagleKernelCachePublication.publish(to: target.path) { descriptor in
            write(Data("NOT AN IMG4".utf8), to: descriptor)
        })
        precondition(!FileManager.default.fileExists(atPath: target.path))
        precondition(bytes(at: backup) == previous)
        precondition(!EagleKernelCachePublication.publish(to: target.path) { descriptor in
            write(Data([0x30, 0x84]), to: descriptor)
        })
        precondition(!FileManager.default.fileExists(atPath: target.path))
        precondition(bytes(at: backup) == previous)
        try noStagingFiles(in: root)

        let concurrent = Data([0x30, 0x84, 0, 0, 0, 4, 0x12, 0x34, 0x56, 0x78])
        precondition(!EagleKernelCachePublication.publish(to: target.path) { descriptor in
            let count = write(valid, to: descriptor)
            try! concurrent.write(to: target) // Another writer claims the active path.
            return count
        })
        precondition(bytes(at: target) == concurrent,
                     "An exclusive publish replaced a concurrent kernelcache")
        precondition(bytes(at: backup) == previous)
        try noStagingFiles(in: root)
        try FileManager.default.removeItem(at: target)

        // A concurrent occupant of the staging name must survive a failed
        // capture. The original open descriptor is moved elsewhere first.
        let substitutedTarget = root.appendingPathComponent("substituted-kernelcache")
        let relocatedStage = root.appendingPathComponent("relocated-stage")
        let occupant = Data("another writer".utf8)
        precondition(!EagleKernelCachePublication.publish(to: substitutedTarget.path) { descriptor in
            _ = write(valid, to: descriptor)
            let names = try! FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.hasPrefix("substituted-kernelcache.eagle-staging-") }
            precondition(names.count == 1)
            let stage = root.appendingPathComponent(names[0])
            try! FileManager.default.moveItem(at: stage, to: relocatedStage)
            try! occupant.write(to: stage)
            return nil
        })
        let stageNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("substituted-kernelcache.eagle-staging-") }
        precondition(stageNames.count == 1)
        precondition(bytes(at: root.appendingPathComponent(stageNames[0])) == occupant,
                     "A failed capture removed a later staging occupant")
        precondition(bytes(at: relocatedStage) == valid)
        try FileManager.default.removeItem(at: root.appendingPathComponent(stageNames[0]))
        try FileManager.default.removeItem(at: relocatedStage)
        try noStagingFiles(in: root)

        // A valid replacement must not be renamed as if it were the staged
        // descriptor. A previous active cache stays parked for recovery.
        let changedTarget = root.appendingPathComponent("changed-stage-kernelcache")
        let changedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: changedTarget.path))
        let movedStage = root.appendingPathComponent("changed-stage-moved")
        let validOccupant = Data([0x30, 0x84, 0, 0, 0, 4, 0xaa, 0xbb, 0xcc, 0xdd])
        try previous.write(to: changedTarget)
        precondition(!EagleKernelCachePublication.publish(
            to: changedTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: changedTarget.path
                ), case .parked = receipt else { return false }
                let names = try! FileManager.default.contentsOfDirectory(atPath: root.path)
                    .filter { $0.hasPrefix("changed-stage-kernelcache.eagle-staging-") }
                precondition(names.count == 1)
                let stage = root.appendingPathComponent(names[0])
                try! FileManager.default.moveItem(at: stage, to: movedStage)
                try! validOccupant.write(to: stage)
                return true
            },
            writeStaged: { write(valid, to: $0) }
        ))
        precondition(!FileManager.default.fileExists(atPath: changedTarget.path))
        precondition(bytes(at: changedBackup) == previous)
        precondition(bytes(at: movedStage) == valid)
        let changedNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("changed-stage-kernelcache.eagle-staging-") }
        precondition(changedNames.count == 1 &&
                     bytes(at: root.appendingPathComponent(changedNames[0])) == validOccupant)
        try FileManager.default.removeItem(at: root.appendingPathComponent(changedNames[0]))
        try FileManager.default.removeItem(at: movedStage)
        try noStagingFiles(in: root)

        // If the stage changed during writing, reject before moving the
        // existing cache out of the active pathname.
        let earlyTarget = root.appendingPathComponent("early-changed-stage")
        let earlyBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: earlyTarget.path))
        let earlyMoved = root.appendingPathComponent("early-stage-moved")
        try previous.write(to: earlyTarget)
        var parkCalled = false
        precondition(!EagleKernelCachePublication.publish(
            to: earlyTarget.path,
            beforePublish: {
                parkCalled = true
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: earlyTarget.path
                ), case .parked = receipt else { return false }
                return true
            },
            writeStaged: { descriptor in
                let count = write(valid, to: descriptor)
                let names = try! FileManager.default.contentsOfDirectory(atPath: root.path)
                    .filter { $0.hasPrefix("early-changed-stage.eagle-staging-") }
                precondition(names.count == 1)
                let stage = root.appendingPathComponent(names[0])
                try! FileManager.default.moveItem(at: stage, to: earlyMoved)
                try! validOccupant.write(to: stage)
                return count
            }
        ))
        precondition(!parkCalled && bytes(at: earlyTarget) == previous)
        precondition(!FileManager.default.fileExists(atPath: earlyBackup.path))
        let earlyNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("early-changed-stage.eagle-staging-") }
        precondition(earlyNames.count == 1 &&
                     bytes(at: root.appendingPathComponent(earlyNames[0])) == validOccupant)
        precondition(bytes(at: earlyMoved) == valid)
        try FileManager.default.removeItem(at: root.appendingPathComponent(earlyNames[0]))
        try FileManager.default.removeItem(at: earlyMoved)
        try noStagingFiles(in: root)

        let linkedTarget = root.appendingPathComponent("linked-stage-kernelcache")
        let linkedOther = root.appendingPathComponent("linked-stage-other")
        precondition(!EagleKernelCachePublication.publish(to: linkedTarget.path) { descriptor in
            _ = write(valid, to: descriptor)
            let names = try! FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.hasPrefix("linked-stage-kernelcache.eagle-staging-") }
            precondition(names.count == 1)
            try! FileManager.default.linkItem(
                at: root.appendingPathComponent(names[0]), to: linkedOther
            )
            return nil
        })
        let linkedNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("linked-stage-kernelcache.eagle-staging-") }
        precondition(linkedNames.count == 1)
        precondition(bytes(at: root.appendingPathComponent(linkedNames[0])) == valid)
        precondition(bytes(at: linkedOther) == valid)
        try FileManager.default.removeItem(at: root.appendingPathComponent(linkedNames[0]))
        try FileManager.default.removeItem(at: linkedOther)
        try noStagingFiles(in: root)

        precondition(EagleKernelCachePublication.publish(to: target.path) { descriptor in
            write(valid, to: descriptor)
        })
        precondition(bytes(at: target) == valid)
        try FileManager.default.removeItem(at: backup)
        precondition(!FileManager.default.fileExists(atPath: backup.path))
        try noStagingFiles(in: root)

        let victim = root.appendingPathComponent("victim")
        try previous.write(to: victim)
        let linked = root.appendingPathComponent("linked-kernelcache")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: victim)
        precondition(EagleKernelCachePublication.preflightCapturePaths(at: linked.path))
        precondition(bytes(at: victim) == previous,
                     "Capture preflight followed the active symlink")
        precondition(EagleKernelCachePublication.parkExisting(at: linked.path))
        precondition(!FileManager.default.fileExists(atPath: linked.path))
        precondition(EagleKernelCachePublication.publish(to: linked.path) { descriptor in
            write(valid, to: descriptor)
        })
        try FileManager.default.removeItem(at: URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: linked.path)))
        precondition(bytes(at: victim) == previous)
        precondition(bytes(at: linked) == valid)

        let hardlinked = root.appendingPathComponent("hardlinked-kernelcache")
        try FileManager.default.linkItem(at: victim, to: hardlinked)
        precondition(EagleKernelCachePublication.parkExisting(at: hardlinked.path))
        precondition(EagleKernelCachePublication.publish(to: hardlinked.path) { descriptor in
            write(valid, to: descriptor)
        })
        try FileManager.default.removeItem(at: URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: hardlinked.path)))
        precondition(bytes(at: victim) == previous)
        precondition(bytes(at: hardlinked) == valid)

        let directory = root.appendingPathComponent("directory-kernelcache")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: directory.path))
        precondition(!EagleKernelCachePublication.parkExisting(at: directory.path))
        precondition(!EagleKernelCachePublication.publish(to: directory.path) { descriptor in
            write(valid, to: descriptor)
        })
        var isDirectory: ObjCBool = false
        precondition(FileManager.default.fileExists(atPath: directory.path,
                                                   isDirectory: &isDirectory) && isDirectory.boolValue)
        try noStagingFiles(in: root)
        precondition(EagleKernelCachePublication.parkExisting(at: root.appendingPathComponent("missing").path))

        let lateTarget = root.appendingPathComponent("late-backup-kernelcache")
        let lateBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: lateTarget.path))
        var lateParking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let latePublication = EagleKernelCachePublication.publishWithReceipt(
            to: lateTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: lateTarget.path) else { return false }
                lateParking = receipt
                guard case .noPrevious = receipt else {
                    preconditionFailure("No active cache was parked")
                }
                try! previous.write(to: lateBackup) // A competing writer appears after the check.
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        precondition(EagleKernelCachePublication.finishCapture(
            latePublication, at: lateTarget.path, parking: lateParking,
            validatePublished: { true }
        ) == .validated)
        precondition(bytes(at: lateTarget) == valid)
        precondition(bytes(at: lateBackup) == previous,
                     "Capture discarded a backup that appeared after the absent-path check")
        try noStagingFiles(in: root)

        let strandedTarget = root.appendingPathComponent("stranded-kernelcache")
        let strandedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: strandedTarget.path))
        try previous.write(to: strandedBackup)
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: strandedTarget.path))
        if let _ = EagleKernelCachePublication.parkExistingForCapture(at: strandedTarget.path) {
            preconditionFailure("A stranded backup was admitted for capture")
        }
        precondition(!EagleKernelCachePublication.parkExisting(at: strandedTarget.path),
                     "Automatic capture claimed an earlier recovery backup")
        precondition(!EagleKernelCachePublication.publish(
            to: strandedTarget.path,
            beforePublish: { EagleKernelCachePublication.parkExisting(at: strandedTarget.path) },
            writeStaged: { write(valid, to: $0) }
        ))
        precondition(bytes(at: strandedBackup) == previous)
        precondition(!FileManager.default.fileExists(atPath: strandedTarget.path))
        try noStagingFiles(in: root)

        let strandedLink = root.appendingPathComponent("stranded-link-kernelcache")
        let strandedLinkBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: strandedLink.path))
        try FileManager.default.createSymbolicLink(at: strandedLinkBackup, withDestinationURL: victim)
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: strandedLink.path))
        precondition(!EagleKernelCachePublication.parkExisting(at: strandedLink.path),
                     "Automatic capture claimed an earlier backup symlink")
        precondition(bytes(at: victim) == previous)

        let blockedTarget = root.appendingPathComponent("blocked-kernelcache")
        let blockedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: blockedTarget.path))
        try previous.write(to: blockedTarget)
        try FileManager.default.createDirectory(at: blockedBackup, withIntermediateDirectories: false)
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: blockedTarget.path))
        precondition(!EagleKernelCachePublication.parkExisting(at: blockedTarget.path))
        precondition(bytes(at: blockedTarget) == previous,
                     "A blocked backup displaced the active cache")
        let occupiedTarget = root.appendingPathComponent("occupied-kernelcache")
        let occupiedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: occupiedTarget.path))
        try previous.write(to: occupiedTarget)
        try valid.write(to: occupiedBackup)
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: occupiedTarget.path))
        precondition(!EagleKernelCachePublication.parkExisting(at: occupiedTarget.path))
        precondition(bytes(at: occupiedTarget) == previous,
                     "Parking displaced an active cache despite occupied backup")
        precondition(bytes(at: occupiedBackup) == valid,
                     "Parking overwrote a recoverable backup")

        let clearedTarget = root.appendingPathComponent("clear-kernelcache")
        let clearedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: clearedTarget.path))
        let crashedStage = root.appendingPathComponent(
            "clear-kernelcache.eagle-staging-" + UUID().uuidString)
        let linkedStage = root.appendingPathComponent(
            "clear-kernelcache.eagle-staging-" + UUID().uuidString)
        let unrelated = root.appendingPathComponent("clear-kernelcache.eagle-staging-user-file")
        try valid.write(to: clearedTarget)
        try previous.write(to: clearedBackup)
        try valid.write(to: crashedStage)
        try FileManager.default.createSymbolicLink(at: linkedStage, withDestinationURL: victim)
        try previous.write(to: unrelated)
        precondition(EagleKernelCachePublication.backupMayExist(at: clearedTarget.path))
        precondition(!EagleKernelCachePublication.removeStoredCaches(at: clearedTarget.path),
                     "Reset deleted a parked recovery copy")
        precondition(bytes(at: clearedTarget) == valid)
        precondition(bytes(at: clearedBackup) == previous)
        precondition(FileManager.default.fileExists(atPath: crashedStage.path))
        // Simulate a deliberate external recovery/export step before using
        // the ordinary reset. The app reset itself must never unlink backup.
        precondition(clearedBackup.path.withCString { Darwin.unlink($0) } == 0)
        precondition(!EagleKernelCachePublication.backupMayExist(at: clearedTarget.path))
        precondition(EagleKernelCachePublication.removeStoredCaches(at: clearedTarget.path))
        precondition(!FileManager.default.fileExists(atPath: clearedTarget.path))
        precondition(!FileManager.default.fileExists(atPath: clearedBackup.path))
        precondition(!FileManager.default.fileExists(atPath: crashedStage.path))
        precondition(!FileManager.default.fileExists(atPath: linkedStage.path))
        precondition(bytes(at: victim) == previous,
                     "Reset followed a staging symlink")
        precondition(bytes(at: unrelated) == previous,
                     "Reset removed a file outside Eagle's staging namespace")

        let symlinkBackupTarget = root.appendingPathComponent("clear-symlink-backup")
        let symlinkBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: symlinkBackupTarget.path))
        try valid.write(to: symlinkBackupTarget)
        try FileManager.default.createSymbolicLink(at: symlinkBackup, withDestinationURL: victim)
        precondition(!EagleKernelCachePublication.removeStoredCaches(at: symlinkBackupTarget.path))
        precondition(bytes(at: symlinkBackupTarget) == valid)
        precondition(bytes(at: victim) == previous)

        let linkedClear = root.appendingPathComponent("clear-link")
        try FileManager.default.createSymbolicLink(at: linkedClear, withDestinationURL: victim)
        precondition(EagleKernelCachePublication.removeStoredCaches(at: linkedClear.path))
        precondition(bytes(at: victim) == previous,
                     "Reset followed a kernelcache symlink")

        let failedClear = root.appendingPathComponent("clear-directory")
        try FileManager.default.createDirectory(at: failedClear, withIntermediateDirectories: false)
        precondition(!EagleKernelCachePublication.removeExactFile(at: failedClear.path))
        precondition(!EagleKernelCachePublication.removeStoredCaches(at: failedClear.path))
        precondition(FileManager.default.fileExists(atPath: failedClear.path))
        let dangling = root.appendingPathComponent("dangling-temp")
        let missingVictim = root.appendingPathComponent("missing-victim")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: missingVictim)
        precondition(EagleKernelCachePublication.removeExactFile(at: dangling.path))
        var danglingInfo = stat()
        precondition(dangling.path.withCString { Darwin.lstat($0, &danglingInfo) } != 0)
        precondition(!EagleKernelCachePublication.publish(to: "") { _ in valid.count })

        // Publication can reject after it has parked the previous active
        // cache. That is a recovery state, even without a published receipt.
        let lateRejectTarget = root.appendingPathComponent("late-reject-kernelcache")
        let lateRejectBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: lateRejectTarget.path))
        try previous.write(to: lateRejectTarget)
        var parkingBeforeReject: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let lateRejection = EagleKernelCachePublication.publishWithReceipt(
            to: lateRejectTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: lateRejectTarget.path) else { return false }
                parkingBeforeReject = receipt
                return false // Inject failure after parking, before publish.
            },
            writeStaged: { write(valid, to: $0) }
        )
        guard case .parked = parkingBeforeReject else {
            preconditionFailure("Late rejection did not park the previous cache")
        }
        var lateValidationCalled = false
        precondition(EagleKernelCachePublication.finishCapture(
            lateRejection, at: lateRejectTarget.path,
            parking: parkingBeforeReject,
            validatePublished: { lateValidationCalled = true; return true }
        ) == .recoveryRequired)
        precondition(!lateValidationCalled)
        precondition(!FileManager.default.fileExists(atPath: lateRejectTarget.path))
        precondition(bytes(at: lateRejectBackup) == previous,
                     "Late rejection lost the parked prior cache")
        precondition(EagleKernelCachePublication.finishCapture(
            .rejected, at: lateRejectTarget.path,
            parking: .noPrevious,
            validatePublished: { fatalError("Unexpected validation") }
        ) == .notPublished)

        // Replace the active pathname between the two real lstat calls. The
        // helper may park the replacement, but must not lose that mutation by
        // returning an ordinary pre-publish rejection.
        let racedTarget = root.appendingPathComponent("raced-active-kernelcache")
        let racedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: racedTarget.path))
        let observedOriginal = root.appendingPathComponent("raced-observed-original")
        let racedReplacement = root.appendingPathComponent("raced-replacement")
        try previous.write(to: racedTarget)
        try valid.write(to: racedReplacement)
        var racedParking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let racedPublication = EagleKernelCachePublication.publishWithReceipt(
            to: racedTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: racedTarget.path,
                    afterObservation: {
                        try! FileManager.default.moveItem(at: racedTarget, to: observedOriginal)
                        try! FileManager.default.moveItem(at: racedReplacement, to: racedTarget)
                    }
                ) else { return false }
                racedParking = receipt
                if case .uncertainParked = receipt { return false }
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        guard case .uncertainParked = racedParking else {
            preconditionFailure("A substituted active inode was claimed as our backup")
        }
        var racedValidationCalled = false
        precondition(EagleKernelCachePublication.finishCapture(
            racedPublication, at: racedTarget.path, parking: racedParking,
            validatePublished: { racedValidationCalled = true; return true }
        ) == .recoveryRequired)
        precondition(!racedValidationCalled)
        precondition(!FileManager.default.fileExists(atPath: racedTarget.path))
        precondition(bytes(at: observedOriginal) == previous)
        precondition(bytes(at: racedBackup) == valid,
                     "Uncertain parked inode was deleted after a race")

        // An active file can also appear after the first ENOENT. If that
        // newly arrived file is parked, the caller still owns an uncertain
        // mutation and must not classify it as no previous cache.
        let bornTarget = root.appendingPathComponent("born-active-kernelcache")
        let bornBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: bornTarget.path))
        let bornReplacement = root.appendingPathComponent("born-replacement")
        try valid.write(to: bornReplacement)
        var bornParking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let bornPublication = EagleKernelCachePublication.publishWithReceipt(
            to: bornTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: bornTarget.path,
                    afterObservation: {
                        try! FileManager.default.moveItem(at: bornReplacement, to: bornTarget)
                    }
                ) else { return false }
                bornParking = receipt
                if case .uncertainParked = receipt { return false }
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        guard case .uncertainParked = bornParking else {
            preconditionFailure("A newly arrived active inode was claimed as absent")
        }
        precondition(EagleKernelCachePublication.finishCapture(
            bornPublication, at: bornTarget.path, parking: bornParking,
            validatePublished: { fatalError("Unexpected validation") }
        ) == .recoveryRequired)
        precondition(!FileManager.default.fileExists(atPath: bornTarget.path))
        precondition(bytes(at: bornBackup) == valid)

        // The initially observed cache can disappear without a rename by
        // Eagle. Do not publish a replacement or call XPF while preservation
        // of that original inode is unproved.
        let vanishedTarget = root.appendingPathComponent("vanished-active-kernelcache")
        let vanishedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: vanishedTarget.path))
        let vanishedDisplaced = root.appendingPathComponent("vanished-observed-original")
        try previous.write(to: vanishedTarget)
        var vanishedParking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let vanishedPublication = EagleKernelCachePublication.publishWithReceipt(
            to: vanishedTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: vanishedTarget.path,
                    afterObservation: {
                        try! FileManager.default.moveItem(at: vanishedTarget, to: vanishedDisplaced)
                    }
                ) else { return false }
                vanishedParking = receipt
                switch receipt {
                case .noPrevious, .parked: return true
                case .uncertainParked, .uncertainUnparked: return false
                }
            },
            writeStaged: { write(valid, to: $0) }
        )
        guard case .uncertainUnparked = vanishedParking else {
            preconditionFailure("A disappeared active inode was treated as an ordinary rejection")
        }
        precondition(EagleKernelCachePublication.finishCapture(
            vanishedPublication, at: vanishedTarget.path, parking: vanishedParking,
            validatePublished: { fatalError("XPF ran after uncertain capture rejection") }
        ) == .recoveryRequired)
        precondition(!FileManager.default.fileExists(atPath: vanishedTarget.path))
        precondition(!FileManager.default.fileExists(atPath: vanishedBackup.path))
        precondition(bytes(at: vanishedDisplaced) == previous)

        // Inject an XPF/offset-resolution failure after a valid automatic
        // capture has been published. The exact production finalizer must
        // retain the previous cache until validation has succeeded.
        let resolutionTarget = root.appendingPathComponent("resolution-kernelcache")
        let resolutionBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: resolutionTarget.path))
        try previous.write(to: resolutionTarget)
        var parkingForResolution: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let resolutionPublication = EagleKernelCachePublication.publishWithReceipt(
            to: resolutionTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: resolutionTarget.path) else { return false }
                parkingForResolution = receipt
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        guard case .parked = parkingForResolution else {
            preconditionFailure("The previous cache was not parked")
        }
        var resolutionCalls = 0
        precondition(EagleKernelCachePublication.finishCapture(
            resolutionPublication, at: resolutionTarget.path,
            parking: parkingForResolution,
            validatePublished: { resolutionCalls += 1; return false }
        ) == .recoveryRequired)
        precondition(resolutionCalls == 1)
        precondition(bytes(at: resolutionBackup) == previous,
                     "An offset failure discarded the recoverable backup")
        precondition(bytes(at: resolutionTarget) == valid)
        precondition(!EagleKernelCachePublication.preflightCapturePaths(at: resolutionTarget.path),
                     "An unresolved backup was silently admitted for another capture")

        let resolvedTarget = root.appendingPathComponent("resolved-kernelcache")
        let resolvedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: resolvedTarget.path))
        try previous.write(to: resolvedTarget)
        var parkingForSuccess: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let resolvedPublication = EagleKernelCachePublication.publishWithReceipt(
            to: resolvedTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: resolvedTarget.path) else { return false }
                parkingForSuccess = receipt
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        precondition(EagleKernelCachePublication.finishCapture(
            resolvedPublication, at: resolvedTarget.path,
            parking: parkingForSuccess,
            validatePublished: {
                precondition(bytes(at: resolvedBackup) == previous,
                             "Offset resolution ran after backup discard")
                return true
            }
        ) == .validated)
        precondition(!FileManager.default.fileExists(atPath: resolvedBackup.path))
        precondition(bytes(at: resolvedTarget) == valid)

        // A competing writer can replace the backup name while XPF resolves
        // offsets. The finalizer must keep that new occupant and report it.
        let swappedTarget = root.appendingPathComponent("swapped-backup-kernelcache")
        let swappedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: swappedTarget.path))
        let movedOriginal = root.appendingPathComponent("swapped-backup-original")
        let foreign = Data([0x30, 0x84, 0, 0, 0, 4, 0x11, 0x22, 0x33, 0x44])
        try previous.write(to: swappedTarget)
        var swappedParking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let swappedPublication = EagleKernelCachePublication.publishWithReceipt(
            to: swappedTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: swappedTarget.path) else { return false }
                swappedParking = receipt
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        precondition(EagleKernelCachePublication.finishCapture(
            swappedPublication, at: swappedTarget.path, parking: swappedParking,
            validatePublished: {
                try! FileManager.default.moveItem(at: swappedBackup, to: movedOriginal)
                try! foreign.write(to: swappedBackup)
                return true
            }
        ) == .validatedWithBackup)
        precondition(bytes(at: swappedTarget) == valid)
        precondition(bytes(at: movedOriginal) == previous)
        precondition(bytes(at: swappedBackup) == foreign,
                     "Capture deleted a substituted backup inode")

        let ownedLinkedTarget = root.appendingPathComponent("owned-backup-link-kernelcache")
        let ownedLinkedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: ownedLinkedTarget.path))
        try FileManager.default.createSymbolicLink(at: ownedLinkedTarget, withDestinationURL: victim)
        var ownedLinkedParking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
        let ownedLinkedPublication = EagleKernelCachePublication.publishWithReceipt(
            to: ownedLinkedTarget.path,
            beforePublish: {
                guard let receipt = EagleKernelCachePublication.parkExistingForCapture(
                    at: ownedLinkedTarget.path) else { return false }
                ownedLinkedParking = receipt
                return true
            },
            writeStaged: { write(valid, to: $0) }
        )
        precondition(EagleKernelCachePublication.finishCapture(
            ownedLinkedPublication, at: ownedLinkedTarget.path, parking: ownedLinkedParking,
            validatePublished: { true }
        ) == .validated)
        var ownedLinkedBackupState = stat()
        precondition(ownedLinkedBackup.path.withCString {
            Darwin.lstat($0, &ownedLinkedBackupState)
        } != 0)
        precondition(bytes(at: victim) == previous,
                     "Deleting the owned backup symlink followed its target")

        print("PASS: automatic capture retains backup through validation, late rejection and pathname substitution")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-kernelcache-stage-") as directory:
        root = Path(directory)
        tests = root / "Checks.swift"
        tests.write_text(fixture.replace("/* ACTUAL_HELPER */", helper))
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(tests), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary), str(root)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
