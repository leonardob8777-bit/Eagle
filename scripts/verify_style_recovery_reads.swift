import Darwin
import Foundation

@MainActor enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static var cases = 0
    static var baseCalls = 0
    static var primaryRestores = 0
    static var fallbackChecks = 0
    static var fallbackRestores = 0
    static var archived = 0
    static var forgottenPaths = 0
    static var activeClears = 0
    static var cardRestores = 0
    static var wallpaperRestores = 0
    static var gateReleases = 0
    static var syncFailure = false
    static var failOnSyncCall = 0
    static var syncCalls = 0
    static func fsync(_ descriptor: Int32) -> Int32 {
        syncCalls += 1
        if syncFailure || syncCalls == failOnSyncCall { return -1 }
        return Darwin.fsync(descriptor)
    }
    static var names: [String] { ["LastChange.plist", "PendingChange.plist", "OriginalPasscode.plist"] }
    static func file(_ name: String) -> URL { root.appendingPathComponent(name) }
    static let originals = [CompleteStyleFileSnapshot(path: "/cache/東京/0.png", data: Data([0, 1, 255]))]
    static var snapshot: CompleteStyleUndoSnapshot {
        var value = CompleteStyleUndoSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            previousActiveName: "Old", previousActivePackID: "neon", previousVisualPackID: "neon",
            passcodeFiles: originals, cardFile: nil, installedWallpaperPaths: ["/poster/A"], changedComponents: ["passcode"])
        value.transactionID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
        return value
    }
    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) {
        do { let result = try value(); precondition(result, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }
    static func taggedError(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("FAIL: expected tagged read error") }
        catch is EagleStyleRecoveryReadError {}
        catch { preconditionFailure("FAIL: untagged error \(error)") }
    }
    static func encode<T: Encodable>(_ value: T, format: PropertyListSerialization.PropertyListFormat = .binary) throws -> Data {
        let encoder = PropertyListEncoder(); encoder.outputFormat = format
        return try encoder.encode(value)
    }
    static func reset() throws {
        for item in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: item)
        }
        baseCalls = 0; primaryRestores = 0; fallbackChecks = 0; fallbackRestores = 0; archived = 0
        forgottenPaths = 0; activeClears = 0; cardRestores = 0; wallpaperRestores = 0; gateReleases = 0
        syncFailure = false
        failOnSyncCall = 0
        syncCalls = 0
        EagleStylePasscodeMutationJournal.shared.reset()
    }
    static func run(_ action: () throws -> Void) throws { try reset(); try action(); cases += 1 }
    static func seedStores() throws {
        try encode(snapshot).write(to: file(names[0]))
        try encode(snapshot).write(to: file(names[1]))
        try encode(originals).write(to: file(names[2]))
    }
    static func bytes() throws -> [String: Data] {
        try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: file($0))) })
    }
    static func readerCases() throws {
        try run {
            let missing = file("missing.plist")
            require(try !EagleStyleRecoveryFileReader.hasEntry(at: missing), "metadata presence invented a missing file")
            require(try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: missing) == nil,
                    "genuine missing file did not return nil")
            require(try EagleStyleRecoveryFileReader.readDataIfPresent(at: file("missing/child.plist")) == nil,
                    "genuine missing directory did not return nil")
            let guardian = GuardianReadHarness()
            require(guardian.pendingRecovery.checkpoint == nil && guardian.pendingRecovery.errorMessage == nil,
                    "absent pending recovery became a Guardian error")
            require(guardian.statusTitle(hasPendingIssue: false) == "Recovery points available", "clean Guardian status changed")
            require(guardian.statusTitle(hasPendingIssue: true) == "Action needed", "Guardian hid pending error status")
            guardian.invalidCheckpointCount = 1
            require(guardian.statusTitle(hasPendingIssue: false) == "Action needed", "Guardian hid invalid checkpoint status")
        }
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            try run {
                let target = file("value.plist")
                let data = try encode(snapshot, format: format); try data.write(to: target)
                require(try EagleStyleRecoveryFileReader.hasEntry(at: target), "metadata presence lost a valid file")
                let loaded = try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: target)
                require(loaded?.passcodeFiles.first?.data == originals[0].data && loaded?.installedWallpaperPaths == ["/poster/A"], "valid snapshot changed")
                require(try Data(contentsOf: target) == data, "read rewrote the snapshot")
            }
        }
        try run {
            var large = snapshot
            large.cardFile = CompleteStyleFileSnapshot(
                path: "/cache/card.png", data: Data(repeating: 0xa5, count: 20 * 1024 * 1024)
            )
            let encoded = try encode(large)
            let target = file("large-valid.plist")
            try encoded.write(to: target)
            let loaded = try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: target)
            require(loaded?.cardFile?.data == large.cardFile?.data, "bounded reader rejected a valid Card-sized recovery record")
        }
        for mode in ["corrupt", "empty", "directory", "symlink", "dangling", "fifo", "permission"] {
            try run {
                let target = file("value.plist")
                switch mode {
                case "corrupt": try Data("broken".utf8).write(to: target)
                case "empty": try Data().write(to: target)
                case "directory": try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                case "symlink", "dangling":
                    let backing = file("backing.plist")
                    if mode == "symlink" { try encode(snapshot).write(to: backing) }
                    try FileManager.default.createSymbolicLink(at: target, withDestinationURL: backing)
                case "fifo":
                    require(Darwin.mkfifo(target.path, S_IRUSR | S_IWUSR) == 0, "could not create FIFO fixture")
                default:
                    try encode(snapshot).write(to: target)
                    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: target.path)
                }
                defer { if mode == "permission" { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path) } }
                require(try EagleStyleRecoveryFileReader.hasEntry(at: target), "metadata presence attempted decoding or rejected an existing entry: " + mode)
                taggedError { _ = try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: target) }
            }
        }
        try run {
            let parent = file("linked-directory")
            try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: file("absent-directory"))
            taggedError { _ = try EagleStyleRecoveryFileReader.readDataIfPresent(at: parent.appendingPathComponent("value.plist")) }
        }
        try run {
            let target = file("race.plist"); try encode(snapshot).write(to: target)
            let manager = DisappearingFileManager(); manager.target = target.path
            taggedError { _ = try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: target, fileManager: manager) }
            require(manager.didRemove, "race fixture did not remove the observed file")
        }
        for mode in ["regular", "symlink", "fifo"] {
            try run {
                let target = file("replaced.plist")
                try encode(snapshot).write(to: target)
                let manager = ReplacingFileManager()
                manager.target = target.path
                manager.mode = mode
                taggedError { _ = try EagleStyleRecoveryFileReader.readDataIfPresent(at: target, fileManager: manager) }
                require(manager.didReplace, "replacement fixture did not swap the observed file")
            }
        }
        try run {
            let directory = file("replaced-directory")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let target = directory.appendingPathComponent("LastChange.plist")
            try encode(snapshot).write(to: target)
            let backing = file("backing-directory")
            try FileManager.default.createDirectory(at: backing, withIntermediateDirectories: false)
            try encode(snapshot).write(to: backing.appendingPathComponent("LastChange.plist"))
            let manager = ReplacingParentFileManager()
            manager.target = target.path
            manager.parent = directory
            manager.backing = backing
            taggedError { _ = try EagleStyleRecoveryFileReader.readDataIfPresent(at: target, fileManager: manager) }
            require(manager.didReplace, "parent replacement fixture did not swap the directory")
        }
        try run {
            let target = file("oversized.plist")
            try Data().write(to: target)
            let handle = try FileHandle(forWritingTo: target)
            try handle.truncate(atOffset: 1_024 * 1_024 * 1_024 + 1)
            try handle.close()
            require(try EagleStyleRecoveryFileReader.hasEntry(at: target), "oversized evidence disappeared")
            do {
                _ = try EagleStyleRecoveryFileReader.readDataIfPresent(at: target)
                preconditionFailure("FAIL: oversized recovery record was accepted")
            } catch let error as EagleStyleRecoveryReadError {
                require((error.underlying as? URLError)?.code == .dataLengthExceedsMaximum,
                        "oversized record did not report a size limit")
            }
        }
        try run {
            let manager = DeniedFileManager(); manager.target = file("missing.plist").path
            taggedError { _ = try EagleStyleRecoveryFileReader.readDataIfPresent(at: file("missing.plist"), fileManager: manager) }
            do {
                _ = try EagleStyleRecoveryFileReader.hasEntry(at: file("missing.plist"), fileManager: manager)
                preconditionFailure("FAIL: metadata denial became genuine absence")
            } catch let error as CocoaError {
                require(error.code == .fileReadNoPermission, "metadata denial changed its error")
            }
        }
    }
    static func storeCases() throws {
        try run {
            var old = snapshot
            old.transactionID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
            var pending = old
            pending.transactionID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
            let finalBytes = try encode(old)
            let pendingBytes = try encode(pending)
            try finalBytes.write(to: file("LastChange.plist"))
            try pendingBytes.write(to: file("PendingChange.plist"))
            taggedError { _ = try CompleteStyleRecoveryReads.validateLatestUndo() }
            require(try Data(contentsOf: file("LastChange.plist")) == finalBytes &&
                    Data(contentsOf: file("PendingChange.plist")) == pendingBytes,
                    "new pending transaction altered previous final or its own evidence")
            require(archived == 0, "stale Undo preflight started an effect")
        }
        try run {
            var same = snapshot
            same.transactionID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
            try encode(same).write(to: file("LastChange.plist"))
            try encode(same).write(to: file("PendingChange.plist"))
            require(try CompleteStyleRecoveryReads.validateLatestUndo()?.transactionID == same.transactionID,
                    "same-transaction Pending blocked valid Undo")
        }
        try run {
            var legacy = snapshot
            legacy.transactionID = nil
            var unresolved = legacy
            unresolved.displayName = "Unknown legacy transaction"
            let finalBytes = try encode(legacy)
            let pendingBytes = try encode(unresolved)
            let originalBytes = try encode(originals)
            try finalBytes.write(to: file("LastChange.plist"))
            try pendingBytes.write(to: file("PendingChange.plist"))
            try originalBytes.write(to: file("OriginalPasscode.plist"))
            taggedError { _ = try CompleteStyleRecoveryReads.validateLatestUndo() }
            taggedError { try CompleteStyleUndoStore.shared.begin(snapshot) }
            taggedError { try CompleteStyleUndoStore.shared.commit(legacy) }
            CompleteStyleUndoStore.shared.discardPending(ownedBy: snapshot.transactionID)
            taggedError { try CompleteStyleUndoStore.shared.clear() }
            taggedError { try CompletePasscodeOriginalStore.shared.clear() }
            require(try Data(contentsOf: file("LastChange.plist")) == finalBytes &&
                    Data(contentsOf: file("PendingChange.plist")) == pendingBytes,
                    "unknown legacy Pending was deleted by automatic cleanup")
            require(try Data(contentsOf: file("OriginalPasscode.plist")) == originalBytes,
                    "unknown legacy Pending let automatic cleanup remove original Passcode")
            CompleteStyleUndoStore.shared.discardPending()
            require(!FileManager.default.fileExists(atPath: file("PendingChange.plist").path),
                    "explicit Guardian discard could not resolve unknown legacy Pending")
            try CompleteStyleUndoStore.shared.begin(snapshot)
            try CompleteStyleUndoStore.shared.commit(snapshot)
            require(try CompleteStyleRecoveryReads.validateLatestUndo()?.transactionID == snapshot.transactionID,
                    "valid new transaction could not replace legacy final after explicit discard")
        }
        for corruptName in names {
            try run {
                try seedStores(); try Data("preserve-corrupt-evidence".utf8).write(to: file(corruptName))
                let before = try bytes()
                taggedError { _ = try CompleteStyleRecoveryReads.validate() }
                if corruptName == "PendingChange.plist" {
                    let pending = GuardianReadHarness().pendingRecovery
                    require(pending.checkpoint == nil && pending.errorMessage?.isEmpty == false,
                            "Guardian hid a corrupt pending recovery as absence")
                }
                require(CompleteStyleUndoStore.shared.hasSnapshot, "existing final snapshot disappeared from Undo availability")
                taggedError { try CompleteStyleUndoStore.shared.begin(snapshot) }
                taggedError { try CompleteStyleUndoStore.shared.commit(snapshot) }
                taggedError { try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals) }
                taggedError { try CompleteStyleUndoStore.shared.clear() }; CompleteStyleUndoStore.shared.discardPending()
                taggedError { try CompletePasscodeOriginalStore.shared.clear() }
                require(try bytes() == before && archived == 0, "failed read permitted a write, cleanup or archive")
            }
        }
        try run {
            var emptyComponents = snapshot; emptyComponents.changedComponents = []
            try encode(emptyComponents).write(to: file("PendingChange.plist"))
            require(try CompleteStyleRecoveryReads.validate() == nil, "pending-only state pretended to be LastChange")
            require(try CompleteStyleUndoStore.shared.loadPending()?.previousActiveName == "Old", "pending-only record became unavailable")
            let guardian = GuardianReadHarness()
            let pending = guardian.pendingRecovery
            require(pending.checkpoint?.previousName == "Old" && pending.errorMessage == nil,
                    "valid empty-component pending checkpoint became a Guardian error")
            guardian.checkpointFailure = true
            require(guardian.pendingRecovery.checkpoint == nil && guardian.pendingRecovery.errorMessage?.isEmpty == false,
                    "Guardian hid checkpoint validation failure as absence")
            CompleteStyleUndoStore.shared.discardPending(ownedBy: snapshot.transactionID)
            require(!FileManager.default.fileExists(atPath: file("PendingChange.plist").path), "valid pending-only discard was blocked by nil LastChange")
        }
        try run {
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
            try CompleteStyleUndoStore.shared.begin(snapshot)
            require(try CompleteStyleUndoStore.shared.loadPending()?.installedWallpaperPaths == ["/poster/A"], "begin did not preserve pending fields")
            try CompleteStyleUndoStore.shared.commit(snapshot)
            require(archived == 1 && !FileManager.default.fileExists(atPath: file("PendingChange.plist").path), "commit sequence changed")
            require(try CompleteStyleUndoStore.shared.load()?.previousActivePackID == "neon", "commit did not preserve final snapshot")
            try CompleteStyleUndoStore.shared.clear()
            require(!FileManager.default.fileExists(atPath: file("LastChange.plist").path), "valid clear failed")
            require(FileManager.default.fileExists(atPath: file("OriginalPasscode.plist").path), "Undo clear removed originals")
            try CompletePasscodeOriginalStore.shared.clear()
            require(!FileManager.default.fileExists(atPath: file("OriginalPasscode.plist").path), "valid original clear failed")
        }
        try run {
            syncFailure = true
            do {
                try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
                preconditionFailure("FAIL: failed original fsync was accepted")
            } catch CompleteStyleEngineError.passcodeOriginalBackupFailed {}
            do {
                try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
                preconditionFailure("FAIL: unsynced leftover used the ordinary Apply fast path")
            } catch CompleteStyleEngineError.passcodeOriginalBackupFailed {}
            syncFailure = false
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
            require(try CompletePasscodeOriginalStore.shared.load()?.first?.data == originals[0].data,
                    "retry after original sync failure lost the verified backup")
        }
        try run {
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
            let synced = syncCalls
            syncFailure = true
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
            require(syncCalls == synced,
                    "ordinary Apply repeated sync for an unchanged proven backup")
            do {
                try CompletePasscodeOriginalStore.shared.saveIfNeeded(
                    originals, requireDurableExisting: true
                )
                preconditionFailure("FAIL: re-arm accepted an unsynced existing original")
            } catch CompleteStyleEngineError.passcodeOriginalBackupFailed {}
            syncFailure = false
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(
                originals, requireDurableExisting: true
            )
            require(try CompletePasscodeOriginalStore.shared.load()?.first?.data == originals[0].data,
                    "re-arm sync retry lost the original")
        }
        try run {
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals)
            let before = try Data(contentsOf: file("OriginalPasscode.plist"))
            let variant = CompleteStyleFileSnapshot(path: "/cache/東京/1.png", data: Data([2, 3, 4]))
            failOnSyncCall = syncCalls + 2 // file sync succeeds; directory sync fails
            var writerStarted = false
            do {
                try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals + [variant])
                writerStarted = true
            } catch CompleteStyleEngineError.passcodeOriginalBackupFailed {}
            require(!writerStarted, "failed backup merge permitted a system writer")
            require(try Data(contentsOf: file("OriginalPasscode.plist")) == before,
                    "failed backup merge did not restore previous bytes")
            failOnSyncCall = 0
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(originals + [variant])
            require(try CompletePasscodeOriginalStore.shared.load()?.count == 2,
                    "backup merge could not retry after directory sync failure")
        }
        try run {
            try seedStores()
            let before = try bytes()
            do {
                try CompleteStyleUndoStore.shared.clear(removing: { _ in throw CocoaError(.fileWriteUnknown) })
                preconditionFailure("FAIL: denied Pending deletion was accepted")
            } catch {}
            require(try bytes() == before, "denied first deletion changed recovery records")
        }
        try run {
            try seedStores()
            let before = try bytes()
            do {
                try CompleteStyleUndoStore.shared.clear(removing: { _ in })
                preconditionFailure("FAIL: dropped deletion was accepted")
            } catch {}
            require(try bytes() == before, "dropped deletion changed recovery records")
        }
        try run {
            try seedStores()
            let finalBytes = try Data(contentsOf: file("LastChange.plist"))
            do {
                try CompleteStyleUndoStore.shared.clear(removing: { url in
                    if url.lastPathComponent == "LastChange.plist" { throw CocoaError(.fileWriteUnknown) }
                    try FileManager.default.removeItem(at: url)
                })
                preconditionFailure("FAIL: denied LastChange deletion was accepted")
            } catch {}
            require(try Data(contentsOf: file("LastChange.plist")) == finalBytes &&
                    !FileManager.default.fileExists(atPath: file("PendingChange.plist").path),
                    "failed final deletion lost the valid Undo record or ignored Pending-first order")
        }
    }
    static func fallbackCases() throws {
        try run {
            try Data("broken".utf8).write(to: file("OriginalPasscode.plist"))
            taggedError { _ = try RecoveryEngine.restoreOriginals() }
            require(baseCalls == 0 && primaryRestores == 0 && fallbackChecks == 0 && fallbackRestores == 0,
                    "a read error selected an alternate backup or began native restoration")
        }
        for empty in [false, true] {
            try run {
                if empty { try encode([CompleteStyleFileSnapshot]()).write(to: file("OriginalPasscode.plist")) }
                require(try RecoveryEngine.restoreOriginals(), "genuine absence/empty changed the prior fallback behavior")
                require(primaryRestores == 0 && fallbackRestores == 1 && fallbackChecks == 1, "valid fallback behavior changed")
            }
        }
        try run {
            try encode(originals).write(to: file("OriginalPasscode.plist"))
            require(try RecoveryEngine.restoreOriginals(), "valid primary restoration failed")
            require(primaryRestores == 1 && fallbackRestores == 0 && baseCalls == 0, "valid primary consulted alternate backup")
            require(!FileManager.default.fileExists(atPath: file("OriginalPasscode.plist").path), "successful primary recovery did not clear its valid snapshot")
        }
        try run {
            EagleStylePasscodeMutationJournal.shared.state = .active
            do {
                _ = try RecoveryEngine.restoreOriginals()
                preconditionFailure("FAIL: active Styles receipt without original reported success")
            } catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {}
            require(fallbackRestores == 0 && fallbackChecks == 0,
                    "active Styles receipt selected unverified direct backup")
        }
        try run {
            try encode(snapshot).write(to: file("LastChange.plist"))
            do {
                _ = try RecoveryEngine.restoreOriginals()
                preconditionFailure("FAIL: Passcode Undo without original reported success")
            } catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {}
            require(fallbackRestores == 0 && fallbackChecks == 0,
                    "Passcode Undo selected unverified direct backup")
        }
        try run {
            let target = file("0.png")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: target)
            EagleStylePasscodeMutationJournal.shared.state = .released([
                .init(path: target.path, data: bytes)
            ])
            require(try !RecoveryEngine.restoreOriginals(),
                    "verified released receipt was not a no-op")
            require(fallbackRestores == 0 && fallbackChecks == 0,
                    "verified released receipt selected direct backup")
            try Data([9, 9, 9]).write(to: target)
            do {
                _ = try RecoveryEngine.restoreOriginals()
                preconditionFailure("FAIL: changed bytes were accepted as released")
            } catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {}
            require(fallbackRestores == 0 && fallbackChecks == 0,
                    "changed released bytes selected unverified direct backup")
        }
    }

    static func passcodeCleanupCases() throws {
        let record = file("OriginalPasscode.plist")
        let undo = file("LastChange.plist")
        let store = CompletePasscodeOriginalStore.shared

        try run {
            // No saved Styles original is an idempotent cleanup.
            try store.clear()
            require(!FileManager.default.fileExists(atPath: record.path), "absent record became a cleanup failure")
        }
        try run {
            let originalBytes = try encode(originals)
            let undoBytes = try encode(snapshot)
            try originalBytes.write(to: record)
            try undoBytes.write(to: undo)
            var attemptedUnlink = false
            do {
                try store.clear(removing: { directory, name in
                    // A real unlinkat error leaves the entry in place.
                    attemptedUnlink = true
                    let status = name.withCString { Darwin.unlinkat(directory, $0, AT_REMOVEDIR) }
                    require(status != 0, "invalid unlinkat flag unexpectedly removed a regular record")
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                })
                preconditionFailure("FAIL: failed unlinkat reported cleanup success")
            } catch {}
            require(attemptedUnlink, "cleanup failure happened before the unlink attempt")
            require(try Data(contentsOf: record) == originalBytes && Data(contentsOf: undo) == undoBytes,
                    "failed unlinkat altered original backup or Undo")
            try store.clear()
            require(try !FileManager.default.fileExists(atPath: record.path) &&
                    Data(contentsOf: undo) == undoBytes,
                    "retry did not remove only the original record")
        }
        try run {
            let originalBytes = try encode(originals)
            let undoBytes = try encode(snapshot)
            try originalBytes.write(to: record)
            try undoBytes.write(to: undo)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            do {
                _ = try RecoveryEngine.restoreOriginals()
                preconditionFailure("FAIL: failed cleanup reported a complete Styles restore")
            } catch CompleteStyleEngineError.passcodeOriginalCleanupFailed {}
            require(primaryRestores == 1 && fallbackRestores == 0,
                    "cleanup error was confused with a preflight error or alternate backup")
            require(try Data(contentsOf: record) == originalBytes && Data(contentsOf: undo) == undoBytes,
                    "post-effect cleanup failure lost original backup or Undo")
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            require(try RecoveryEngine.restoreOriginals(), "retry after post-effect cleanup failure did not restore")
            require(primaryRestores == 2 && !FileManager.default.fileExists(atPath: record.path),
                    "retry did not complete cleanup after restoration")
        }
        try run {
            let originalBytes = try encode(originals)
            try originalBytes.write(to: record)
            try Data("broken Undo".utf8).write(to: undo)
            taggedError { try store.clear(removing: { _, _ in
                preconditionFailure("FAIL: cleanup wrote after invalid Undo preflight")
            }) }
            require(try Data(contentsOf: record) == originalBytes, "validation failure removed original backup")
        }
        try run {
            let originalBytes = try encode(originals)
            try originalBytes.write(to: record)
            do {
                try store.clear(removing: { _, _ in })
                preconditionFailure("FAIL: no-op remove reported cleanup success")
            } catch {}
            require(try Data(contentsOf: record) == originalBytes, "no-op remove altered backup")
            try store.clear()
            require(!FileManager.default.fileExists(atPath: record.path), "retry after no-op remove failed")
        }
        try run {
            let originalBytes = try encode(originals)
            try originalBytes.write(to: record)
            let replacement = Data("new record while cleanup was running".utf8)
            do {
                try store.clear(removing: { _, _ in
                    try replacement.write(to: record, options: .atomic)
                })
                preconditionFailure("FAIL: replaced inode reported cleanup success")
            } catch {}
            require(try Data(contentsOf: record) == replacement,
                    "inode replacement was deleted or hidden by cleanup")
        }
        try run {
            let originalBytes = try encode(originals)
            try originalBytes.write(to: record)
            let link = file("linked-original.plist")
            try FileManager.default.linkItem(at: record, to: link)
            do {
                try store.clear()
                preconditionFailure("FAIL: hardlinked recovery record was removed")
            } catch {}
            require(try Data(contentsOf: record) == originalBytes && Data(contentsOf: link) == originalBytes,
                    "hardlinked recovery record or neighbor changed")
        }
    }

    static func managerCleanupCase() async throws {
        try reset()
        let record = file("OriginalPasscode.plist")
        let undo = file("LastChange.plist")
        let originalBytes = try encode(originals)
        let undoBytes = try encode(snapshot)
        try originalBytes.write(to: record)
        try undoBytes.write(to: undo)
        let manager = RestoreFlowHarness()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        manager.restoreOriginals()
        for _ in 0..<100 where manager.isWorking { try await Task.sleep(nanoseconds: 10_000_000) }
        require(!manager.isWorking && manager.lastResult?.title == "Restore incomplete",
                "post-effect cleanup failure did not produce a partial Styles result")
        require(manager.lastResult?.message ==
                "The digit images were restored, but cleanup of their recovery record needs another attempt. Eagle kept Undo. Card and wallpaper results are listed below.",
                "partial Styles result hid retry or Undo preservation")
        let components = manager.lastResult?.components ?? []
        require(components.count == 3 && components[0].component == .passcode && components[0].state == .failed &&
                components[1].component == .card && components[1].state == .applied &&
                components[2].component == .wallpaper && components[2].state == .applied,
                "post-effect cleanup failure stopped Card or wallpaper restoration")
        require(primaryRestores == 1 && cardRestores == 1 && wallpaperRestores == 1 && gateReleases == 1,
                "partial restore skipped an effect or retained the Passcode gate")
        require(try Data(contentsOf: record) == originalBytes && Data(contentsOf: undo) == undoBytes,
                "partial restore discarded Passcode backup or Undo")
        require(manager.wallpaperPathStorage.clears == 0 && activeClears == 0,
                "partial restore discarded top-level recovery state")

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        manager.restoreOriginals()
        for _ in 0..<100 where manager.isWorking { try await Task.sleep(nanoseconds: 10_000_000) }
        require(!manager.isWorking && manager.lastResult?.title == "Restore complete",
                "retry did not complete Styles restore")
        require(primaryRestores == 2 && cardRestores == 2 && wallpaperRestores == 2 && gateReleases == 2,
                "retry skipped a component or retained the Passcode gate")
        require(!FileManager.default.fileExists(atPath: record.path) && !FileManager.default.fileExists(atPath: undo.path),
                "complete retry retained original backup or Undo")
        require(manager.wallpaperPathStorage.clears == 1 && activeClears == 1,
                "complete retry did not clear completed top-level recovery state")
        cases += 1
    }

    static func managerAlreadyRestoredCase() async throws {
        try reset()
        let digit = file("0.png")
        let original = Data([0, 1, 255])
        try original.write(to: digit)
        EagleStylePasscodeMutationJournal.shared.state = .released([
            .init(path: digit.path, data: original)
        ])
        let manager = RestoreFlowHarness()
        manager.restoreOriginals()
        for _ in 0..<100 where manager.isWorking { try await Task.sleep(nanoseconds: 10_000_000) }
        require(!manager.isWorking && manager.lastResult?.title == "Restore complete",
                "verified released receipt became a Restore failure")
        let passcode = manager.lastResult?.components.first
        require(passcode?.component == .passcode && passcode?.state == .skipped &&
                passcode?.detail == "Passcode was already restored and verified",
                "verified released receipt was reported as missing backup")
        require(primaryRestores == 0 && fallbackRestores == 0,
                "already restored state called a Passcode writer")
        cases += 1
    }

    static func managerWallpaperReceiptCases() async throws {
        for failure in 0..<3 {
            try reset()
            try seedStores()
            let manager = RestoreFlowHarness()
            if failure == 0 { manager.wallpaperPathStorage.failLoad = true }
            if failure == 1 { manager.wallpaperPathStorage.failForget = true }
            if failure == 2 { manager.wallpaperPathStorage.failClear = true }
            manager.restoreOriginals()
            for _ in 0..<100 where manager.isWorking { try await Task.sleep(nanoseconds: 10_000_000) }
            require(!manager.isWorking && manager.lastResult?.title == "Restore incomplete",
                    "wallpaper receipt failure was reported as complete")
            require(manager.lastResult?.components.last?.component == .wallpaper &&
                    manager.lastResult?.components.last?.state == .failed,
                    "wallpaper receipt failure was omitted from component results")
            require(primaryRestores == 1 && cardRestores == 1 && gateReleases == 1,
                    "wallpaper receipt failure blocked unrelated restore work")
            require(FileManager.default.fileExists(atPath: file("LastChange.plist").path) &&
                    manager.wallpaperPathStorage.clears == 0 && activeClears == 0,
                    "wallpaper receipt failure discarded Undo or active recovery state")
            require(wallpaperRestores == (failure == 0 ? 0 : 1),
                    "wallpaper operation ignored preflight or later failure stage")
            if failure == 1 {
                require(manager.wallpaperPathStorage.paths == ["/poster/A"],
                        "failed forget lost the wallpaper receipt")
            }
            cases += 1
        }
    }

    static func managerUndoClearFailureCase() async throws {
        try reset()
        try seedStores()
        let manager = RestoreFlowHarness()
        manager.failUndoClear = true
        manager.restoreOriginals()
        for _ in 0..<100 where manager.isWorking { try await Task.sleep(nanoseconds: 10_000_000) }
        require(!manager.isWorking && manager.lastResult?.title == "Restore incomplete",
                "Undo cleanup failure was reported as completed Restore")
        require(manager.lastResult?.message.contains("could not verify Undo cleanup") == true,
                "Undo cleanup failure was hidden from the result")
        require(activeClears == 0 && manager.canUndo &&
                FileManager.default.fileExists(atPath: file("LastChange.plist").path),
                "Undo cleanup failure cleared active state or its recovery record")
        require(primaryRestores == 1 && cardRestores == 1 && wallpaperRestores == 1 &&
                manager.wallpaperPathStorage.clears == 1,
                "Undo cleanup failure skipped earlier verified restore work")
        cases += 1
    }
}

nonisolated final class DisappearingFileManager: FileManager, @unchecked Sendable {
    var target = ""
    var didRemove = false
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        let attributes = try super.attributesOfItem(atPath: path)
        if path == target { try super.removeItem(atPath: path); didRemove = true }
        return attributes
    }
}
nonisolated final class ReplacingFileManager: FileManager, @unchecked Sendable {
    var target = ""
    var mode = ""
    var didReplace = false
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        let attributes = try super.attributesOfItem(atPath: path)
        if path == target {
            try super.removeItem(atPath: path)
            if mode == "regular" {
                try Data("replacement recovery".utf8).write(to: URL(fileURLWithPath: path))
            } else if mode == "symlink" {
                let backing = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("backing.plist")
                try Data("outside recovery".utf8).write(to: backing)
                try super.createSymbolicLink(atPath: path, withDestinationPath: backing.path)
            } else {
                guard Darwin.mkfifo(path, S_IRUSR | S_IWUSR) == 0 else { throw CocoaError(.fileWriteUnknown) }
            }
            didReplace = true
        }
        return attributes
    }
}
nonisolated final class ReplacingParentFileManager: FileManager, @unchecked Sendable {
    var target = ""
    var parent = URL(fileURLWithPath: "/")
    var backing = URL(fileURLWithPath: "/")
    var didReplace = false
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        let attributes = try super.attributesOfItem(atPath: path)
        if path == target {
            try super.removeItem(at: parent)
            try super.createSymbolicLink(at: parent, withDestinationURL: backing)
            didReplace = true
        }
        return attributes
    }
}
nonisolated final class DeniedFileManager: FileManager, @unchecked Sendable {
    var target = ""
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path == target { throw CocoaError(.fileReadNoPermission) }
        return try super.attributesOfItem(atPath: path)
    }
}
@MainActor enum CompleteStyleEngineError: Error {
    case passcodeOriginalBackupFailed
    case passcodeOriginalCleanupFailed
    case passcodeSafetyRecordFailed
    case passcodeOriginalMissingAfterChange
}
@MainActor enum CompleteStyleComponent: String { case passcode }
@MainActor final class EagleStylePasscodeMutationJournal {
    struct Entry { let path: String; let data: Data }
    enum State { case absent, active, released([Entry]) }
    static let shared = EagleStylePasscodeMutationJournal()
    var state: State = .absent
    func reset() { state = .absent }
    func load() throws -> State { state }
    func markActive() throws { state = .active }
    func validateReleasePayload(originals: [CompleteStyleFileSnapshot]) throws -> [Entry] {
        originals.map { Entry(path: $0.path, data: $0.data) }
    }
    func markReleased(entries: [Entry]) throws {
        guard case .active = state else { throw CocoaError(.fileWriteUnknown) }
        state = .released(entries)
    }
    func matchesReleased(_ entries: [Entry], read: (String, Int) -> Data?) -> Bool {
        !entries.isEmpty && entries.allSatisfy { read($0.path, $0.data.count) == $0.data }
    }
}
@MainActor struct EagleGuardianCheckpoint { let previousName: String? }
@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
@MainActor final class EagleGuardianStore {
    static let shared = EagleGuardianStore()
    func archive(_ snapshot: CompleteStyleUndoSnapshot) throws { Fixture.archived += 1 }
}
@MainActor final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var sbxready = true
    func logmsg(_ message: String) {}
}
@MainActor final class EaglePasscodeThemeManager {
    static let shared = EaglePasscodeThemeManager()
    func hasBackup(targetPath: String) -> Bool { Fixture.fallbackChecks += 1; return true }
    func restoreAll(basePath: String) throws { Fixture.fallbackRestores += 1 }
}
typealias CompletePasscodeStyleEngine = RecoveryEngine
@MainActor struct CompleteStyleComponentResult {
    enum Component { case passcode, card, wallpaper }
    enum State { case applied, skipped, failed }
    let component: Component
    let state: State
    let detail: String
}
@MainActor struct CompleteStyleRunResult {
    let title: String
    let message: String
    let components: [CompleteStyleComponentResult]
}
@MainActor final class FixturePasscodeReservation {
    func release() { Fixture.gateReleases += 1 }
}
@MainActor final class FixtureWallpaperStorage {
    var clears = 0
    var paths = ["/poster/A"]
    var failLoad = false
    var failForget = false
    var failClear = false
    func load() throws -> [String] {
        if failLoad { throw CocoaError(.fileReadCorruptFile) }
        return paths
    }
    func forget(_ removed: [String]) throws {
        if failForget { throw CocoaError(.fileWriteUnknown) }
        paths.removeAll { removed.contains($0) }
        Fixture.forgottenPaths += removed.count
    }
    func clear() throws {
        if failClear { throw CocoaError(.fileWriteUnknown) }
        paths = []
        clears += 1
    }
}
@MainActor enum CompleteCardStyleEngine {
    static func restoreOriginal() throws -> Bool { Fixture.cardRestores += 1; return true }
}
@MainActor enum CompleteWallpaperStyleEngine {
    struct Removal { let removed: Int; let unresolvedPaths: [String] }
    static func removeTrackedDescriptors(paths: [String]) -> Removal {
        Fixture.wallpaperRestores += 1
        return Removal(removed: paths.count, unresolvedPaths: [])
    }
}
@MainActor enum PosterBoardWriter {
    static func refreshCollections() -> Bool { true }
}

@main enum RecoveryReadMain {
    @MainActor static func main() async throws {
        try Fixture.readerCases(); try Fixture.storeCases(); try Fixture.fallbackCases()
        try Fixture.passcodeCleanupCases()
        try await Fixture.managerCleanupCase()
        try await Fixture.managerAlreadyRestoredCase()
        try await Fixture.managerWallpaperReceiptCases()
        try await Fixture.managerUndoClearFailureCase()
        print("PASS: \(Fixture.cases) recovery read/store/fallback/cleanup cases; genuine absence, tagged errors, failed unlink, inode replacement, preservation and retry")
    }
}
