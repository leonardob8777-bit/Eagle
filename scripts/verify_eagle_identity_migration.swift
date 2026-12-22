import Darwin
import Foundation

@main
enum MigrationTransactionChecks {
    enum Injected: Error { case stop }

    static func main() {
        do { try run() }
        catch {
            print("FAIL: \(error) \((error as NSError).userInfo)")
            exit(1)
        }
    }

    static func run() throws {
        if CommandLine.arguments.count > 1 {
            try child()
            return
        }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("EagleMigrationCheck-" + UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }
        try verifyReadOnlyRootStartup(in: base)
        try verifyWorkspaceConflict(in: base)
        let source = base.appendingPathComponent("Source")
        try seed(source, marker: "source")
        let sourceSuite = "eagle.transfer.source." + UUID().uuidString
        let sourceDefaults = UserDefaults(suiteName: sourceSuite)!
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuite) }
        sourceDefaults.setPersistentDomain([
            "eagle.dockGallery.favoriteIDs": ["one", "two"],
            "lara.interfaceLanguage": "es",
            "eagle.completeStyles.wallpaperPaths": [source.appendingPathComponent("Documents/original.bin").path],
            "eagle.engine.preferences.v1": ["notPortable": true],
            "lara.sbx.issuedToken": "notPortable",
        ], forName: sourceSuite)
        precondition(sourceDefaults.synchronize())
        let exporter = EagleIdentityMigrationService(
            home: source, bundleIdentifier: EagleIdentityMigrationService.legacyIdentifier,
            defaults: sourceDefaults, domainName: sourceSuite,
            checkpoint: { phase in print(phase); fflush(stdout) }
        )
        let package = base.appendingPathComponent("Eagle.eaglemigration")
        print("CHECK: export source", terminator: "\n"); fflush(stdout)
        let summary = try exporter.exportPackage(to: package)
        print("CHECK: export complete", terminator: "\n"); fflush(stdout)
        precondition(summary.fileCount >= 3 && summary.byteCount > 0)
        let originalBytes = try Data(contentsOf: source.appendingPathComponent("Documents/original.bin"))
        try verifyLegacyWorkspaceRecovery(from: package, in: base)

        // Abrupt process exits at every publication boundary. Recovery runs
        // in a new process, without access to the exporting process's state.
        for phase in ["journalPublished", "journal", "root:Documents", "root:Library/Application Support",
                      "root:Library/Caches", "preferences", "committed"] {
            print("CHECK: interrupted " + phase); fflush(stdout)
            let target = base.appendingPathComponent(UUID().uuidString)
            try seed(target, marker: "previous")
            let suite = "eagle.transfer.target." + UUID().uuidString
            let preferences = UserDefaults(suiteName: suite)!
            preferences.setPersistentDomain(["previous": "keep"], forName: suite)
            precondition(preferences.synchronize())
            defer { preferences.removePersistentDomain(forName: suite) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = [package.path, target.path, suite, phase]
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 42, "Crash checkpoint was not reached: " + phase)
            let importer = EagleIdentityMigrationService(
                home: target, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
                defaults: preferences, domainName: suite
            )
            try importer.recoverInterruptedImport()
            try importer.recoverInterruptedImport()
            if phase == "committed" {
                precondition(importer.setupComplete)
                let imported = try Data(contentsOf: target.appendingPathComponent("Documents/original.bin"))
                precondition(imported == originalBytes)
                precondition(preferences.persistentDomain(forName: suite)?["eagle.dockGallery.favoriteIDs"] as? [String] == ["one", "two"])
                precondition(preferences.persistentDomain(forName: suite)?["eagle.engine.preferences.v1"] == nil)
                precondition(preferences.persistentDomain(forName: suite)?["lara.sbx.issuedToken"] == nil)
                let paths = preferences.persistentDomain(forName: suite)?["eagle.completeStyles.wallpaperPaths"] as? [String]
                precondition(paths == [target.appendingPathComponent("Documents/original.bin").path])
                let privateRoot = target.appendingPathComponent("Library/.EagleIdentityMigration")
                let previous = try fm.subpathsOfDirectory(atPath: privateRoot.path)
                precondition(previous.contains(where: { $0.hasSuffix("Previous/Documents/previous.txt") }))
            } else {
                precondition(!importer.setupComplete)
                let previous = try Data(contentsOf: target.appendingPathComponent("Documents/previous.txt"))
                precondition(previous == Data("previous".utf8))
                precondition(preferences.persistentDomain(forName: suite)?["previous"] as? String == "keep")
            }
        }

        // A normal completed import preserves all original bytes, hidden
        // recovery markers and all three roots.
        let target = base.appendingPathComponent("Normal")
        try seed(target, marker: "previous")
        let suite = "eagle.transfer.normal." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let savedJournal = base.appendingPathComponent("CommittedJournal.json")
        let journalURL = target.appendingPathComponent("Library/.EagleIdentityMigration/ImportJournal.json")
        let importer = EagleIdentityMigrationService(
            home: target, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: preferences, domainName: suite,
            checkpoint: { phase in
                if phase == "committed" {
                    try Data(contentsOf: journalURL).write(to: savedJournal)
                }
            }
        )
        let imported = try importer.importPackage(from: package)
        precondition(imported.fileCount >= summary.fileCount && importer.setupComplete)
        let marker = target.appendingPathComponent("Library/Application Support/.eagle-complete-styles-legacy-retired.v1")
        let markerBytes = try Data(contentsOf: marker)
        precondition(markerBytes == Data("preserve".utf8))
        do {
            _ = try importer.importPackage(from: package)
            preconditionFailure("A live profile was silently replaced")
        } catch EagleIdentityMigrationService.Failure.alreadyStarted { }

        // A committed journal can remain if unlink failed, or reappear after
        // a crash before its deletion became durable. SetupComplete is
        // authoritative: never replay old imported preferences over a profile
        // that the user has already started changing.
        try Data(contentsOf: savedJournal).write(to: journalURL)
        let afterImport: [String: Any] = [
            "eagle.dockGallery.favoriteIDs": ["changed-after-import"],
            "appearance": "light", "newPreference": true,
        ]
        preferences.setPersistentDomain(afterImport, forName: suite)
        precondition(preferences.synchronize())
        var staleUncommitted = try JSONSerialization.jsonObject(with: Data(contentsOf: savedJournal)) as! [String: Any]
        staleUncommitted["committed"] = false
        try JSONSerialization.data(withJSONObject: staleUncommitted).write(to: journalURL)
        do {
            try importer.recoverInterruptedImport()
            preconditionFailure("An inconsistent journal was allowed to roll back a completed profile")
        } catch EagleIdentityMigrationService.Failure.needsRecovery { }
        precondition(NSDictionary(dictionary: preferences.persistentDomain(forName: suite) ?? [:])
            .isEqual(to: afterImport), "An inconsistent journal changed post-import preferences")
        try Data(contentsOf: savedJournal).write(to: journalURL)
        try importer.recoverInterruptedImport()
        precondition(NSDictionary(dictionary: preferences.persistentDomain(forName: suite) ?? [:])
            .isEqual(to: afterImport), "A residual committed journal overwrote post-import preferences")
        precondition(!fm.fileExists(atPath: journalURL.path))
        try importer.recoverInterruptedImport()

        let changing = EagleIdentityMigrationService(
            home: source, bundleIdentifier: EagleIdentityMigrationService.legacyIdentifier,
            defaults: sourceDefaults, domainName: sourceSuite,
            checkpoint: { phase in
                if phase == "exportSnapshot" {
                    try Data("changed".utf8).write(to: source.appendingPathComponent("Documents/source.txt"))
                }
            }
        )
        do {
            _ = try changing.exportPackage(to: base.appendingPathComponent("Changed.eaglemigration"))
            preconditionFailure("A changing source was announced as fully exported")
        } catch EagleIdentityMigrationService.Failure.changedDuringExport { }
        let sourceAfter = try Data(contentsOf: source.appendingPathComponent("Documents/original.bin"))
        precondition(sourceAfter == originalBytes, "Export changed the old installation's original")

        for replacement in [false, true] {
            let name = replacement ? "ReplacedAfterPublish" : "ChangedAfterPublish"
            let destination = base.appendingPathComponent(name + ".eaglemigration")
            let retainedPackage = base.appendingPathComponent(name + "-retained.eaglemigration")
            let replacementBytes = Data("different file at the same path".utf8)
            let lateChanging = EagleIdentityMigrationService(
                home: source, bundleIdentifier: EagleIdentityMigrationService.legacyIdentifier,
                defaults: sourceDefaults, domainName: sourceSuite,
                checkpoint: { phase in
                    if phase == "afterArchivePublished" {
                        if replacement {
                            try FileManager.default.moveItem(at: destination, to: retainedPackage)
                            try replacementBytes.write(to: destination, options: .withoutOverwriting)
                        }
                        try Data(name.utf8).write(to: source.appendingPathComponent("Documents/source.txt"))
                    }
                }
            )
            do {
                _ = try lateChanging.exportPackage(to: destination)
                preconditionFailure("A late-changing source was announced as exported")
            } catch EagleIdentityMigrationService.Failure.changedDuringExport { }
            if replacement {
                let bytes = try Data(contentsOf: destination)
                precondition(bytes == replacementBytes, "Failure cleanup removed a substituted file")
                precondition(fm.fileExists(atPath: retainedPackage.path))
            } else {
                precondition(!fm.fileExists(atPath: destination.path), "Failure left a private exported package behind")
            }
        }
        print("PASS: transfer, original bytes, preferences, hidden markers, seven real crash boundaries, rollback, residual journal protection, retained prior data and late export cleanup")
    }

    static func verifyReadOnlyRootStartup(in base: URL) throws {
        let fm = FileManager.default
        let home = base.appendingPathComponent("ReadOnlyContainerRoot")
        let library = home.appendingPathComponent("Library")
        try fm.createDirectory(at: library, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        precondition(chmod(library.path, mode_t(0o700)) == 0)
        precondition(chmod(home.path, mode_t(0o555)) == 0)
        defer {
            precondition(chmod(home.path, mode_t(0o700)) == 0)
            precondition(chmod(library.path, mode_t(0o700)) == 0)
        }

        // Prove the fixture denies the exact category of operation that
        // prevented build 105 from reaching its first-launch choices.
        let forbidden = home.appendingPathComponent("RootWriteProbe")
        let probe = open(forbidden.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600))
        if probe >= 0 {
            _ = close(probe)
            _ = unlink(forbidden.path)
            preconditionFailure("Container-root permission fixture did not deny new files")
        }
        precondition(errno == EACCES || errno == EPERM)

        let suite = "eagle.transfer.readonly." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = EagleIdentityMigrationService(
            home: home, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: defaults, domainName: suite
        )
        try service.recoverInterruptedImport()
        precondition(!service.setupComplete)
        try service.completeFreshInstall()
        precondition(service.setupComplete)
        let marker = home.appendingPathComponent("Library/.EagleIdentityMigration/SetupComplete")
        let markerBytes = try Data(contentsOf: marker)
        precondition(markerBytes == Data("EagleIdentity/1\n".utf8))
        precondition(!fm.fileExists(atPath: home.appendingPathComponent(".EagleIdentityMigration").path))

        let relaunched = EagleIdentityMigrationService(
            home: home, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: defaults, domainName: suite
        )
        try relaunched.recoverInterruptedImport()
        precondition(relaunched.setupComplete)
        precondition(!fm.fileExists(atPath: home.appendingPathComponent(".EagleIdentityMigration").path))
        print("PASS: first launch, fresh setup and relaunch with container root 0555 and Library 0700")
    }

    static func verifyLegacyWorkspaceRecovery(from package: URL, in base: URL) throws {
        let fm = FileManager.default
        let home = base.appendingPathComponent("LegacyRecoveryWorkspace")
        try seed(home, marker: "previous")
        let legacy = home.appendingPathComponent(".EagleIdentityMigration")
        let current = home.appendingPathComponent("Library/.EagleIdentityMigration")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let suite = "eagle.transfer.legacy." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.setPersistentDomain(["previous": "keep"], forName: suite)
        precondition(defaults.synchronize())
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = [package.path, home.path, suite, "root:Documents"]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 42, "Legacy import did not reach its crash checkpoint")
        let journal = legacy.appendingPathComponent("ImportJournal.json")
        precondition(fm.fileExists(atPath: journal.path))
        precondition(!fm.fileExists(atPath: current.path))

        let recovering = EagleIdentityMigrationService(
            home: home, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: defaults, domainName: suite
        )
        try recovering.recoverInterruptedImport()
        try recovering.recoverInterruptedImport()
        let previous = try Data(contentsOf: home.appendingPathComponent("Documents/previous.txt"))
        precondition(previous == Data("previous".utf8))
        precondition(defaults.persistentDomain(forName: suite)?["previous"] as? String == "keep")
        precondition(!recovering.setupComplete)
        precondition(!fm.fileExists(atPath: journal.path))
        precondition(!fm.fileExists(atPath: current.path))
        try recovering.completeFreshInstall()
        let markerBytes = try Data(contentsOf: legacy.appendingPathComponent("SetupComplete"))
        precondition(markerBytes == Data("EagleIdentity/1\n".utf8))

        let relaunched = EagleIdentityMigrationService(
            home: home, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: defaults, domainName: suite
        )
        try relaunched.recoverInterruptedImport()
        precondition(relaunched.setupComplete)
        precondition(!fm.fileExists(atPath: current.path))
        print("PASS: legacy workspace retains crash recovery and completed-setup state at its original path")
    }

    static func verifyWorkspaceConflict(in base: URL) throws {
        let fm = FileManager.default
        let home = base.appendingPathComponent("ConflictingMigrationWorkspaces")
        try seed(home, marker: "previous")
        let legacy = home.appendingPathComponent(".EagleIdentityMigration")
        let current = home.appendingPathComponent("Library/.EagleIdentityMigration")
        for directory in [legacy, current] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        let sentinels = [
            (legacy.appendingPathComponent("SetupComplete"), Data("EagleIdentity/1\n".utf8)),
            (legacy.appendingPathComponent("ImportJournal.json"), Data("retain legacy journal".utf8)),
            (current.appendingPathComponent("ImportJournal.json"), Data("retain current journal".utf8)),
        ]
        for (url, bytes) in sentinels { try bytes.write(to: url) }
        let legacyNames = try fm.subpathsOfDirectory(atPath: legacy.path).sorted()
        let currentNames = try fm.subpathsOfDirectory(atPath: current.path).sorted()
        let originalBytes = try Data(contentsOf: home.appendingPathComponent("Documents/original.bin"))
        let suite = "eagle.transfer.conflict." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.setPersistentDomain(["previous": "keep"], forName: suite)
        precondition(defaults.synchronize())
        let service = EagleIdentityMigrationService(
            home: home, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: defaults, domainName: suite
        )
        do {
            try service.recoverInterruptedImport()
            preconditionFailure("Two conflicting migration workspaces were accepted for recovery")
        } catch EagleIdentityMigrationService.Failure.needsRecovery { }
        do {
            try service.completeFreshInstall()
            preconditionFailure("Fresh setup silently accepted two migration workspaces")
        } catch EagleIdentityMigrationService.Failure.needsRecovery { }
        for (url, bytes) in sentinels {
            let actual = try Data(contentsOf: url)
            precondition(actual == bytes, "Conflicting workspace data was changed")
        }
        let retainedLegacyNames = try fm.subpathsOfDirectory(atPath: legacy.path).sorted()
        let retainedCurrentNames = try fm.subpathsOfDirectory(atPath: current.path).sorted()
        precondition(retainedLegacyNames == legacyNames && retainedCurrentNames == currentNames)
        let retainedOriginalBytes = try Data(contentsOf: home.appendingPathComponent("Documents/original.bin"))
        precondition(retainedOriginalBytes == originalBytes)
        precondition(defaults.persistentDomain(forName: suite)?["previous"] as? String == "keep")
        print("PASS: conflicting workspaces reject recovery and fresh setup without changing journals, originals or preferences")
    }

    static func child() throws {
        let package = URL(fileURLWithPath: CommandLine.arguments[1])
        let home = URL(fileURLWithPath: CommandLine.arguments[2])
        let suite = CommandLine.arguments[3]
        let stop = CommandLine.arguments[4]
        let service = EagleIdentityMigrationService(
            home: home, bundleIdentifier: EagleIdentityMigrationService.newIdentifier,
            defaults: UserDefaults(suiteName: suite)!, domainName: suite,
            checkpoint: { phase in if phase == stop { _exit(42) } }
        )
        _ = try service.importPackage(from: package)
        preconditionFailure("Checkpoint did not interrupt import")
    }

    static func seed(_ home: URL, marker: String) throws {
        let fm = FileManager.default
        for path in ["Documents", "Library/Application Support", "Library/Caches"] {
            try fm.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try Data(marker.utf8).write(to: home.appendingPathComponent("Documents/" + marker + ".txt"))
        try Data((0..<4_096).map { UInt8($0 % 251) }).write(to: home.appendingPathComponent("Documents/original.bin"))
        try Data("preserve".utf8).write(to: home.appendingPathComponent("Library/Application Support/.eagle-complete-styles-legacy-retired.v1"))
        try Data("offline".utf8).write(to: home.appendingPathComponent("Library/Caches/offline.dat"))
        try Data().write(to: home.appendingPathComponent("Documents/empty.marker"))
    }
}
