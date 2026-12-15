#!/usr/bin/env python3
"""Verify explicit recovery read errors with scratch files and simulated effects."""
from pathlib import Path
import difflib
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

REFERENCE = "4b4b810"
STORAGE_REFERENCE = "397c8c9"
VIEW = app_source_path("views/styles/CompleteStylesView.swift")
GUARDIAN = app_source_path("views/system/EagleSystemView.swift")

PENDING_RECOVERY = '''    var pendingRecovery: (checkpoint: EagleGuardianCheckpoint?, errorMessage: String?) {
        do {
            guard let snapshot = try CompleteStyleUndoStore.shared.loadPending() else {
                return (nil, nil)
            }
            return (try makeCheckpoint(from: snapshot, allowEmptyComponents: true), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }'''
STATUS_TITLE = '''    func statusTitle(hasPendingIssue: Bool) -> String {
        if invalidCheckpointCount > 0 || hasPendingIssue {
            return EagleLocalization.text(en: "Action needed", es: "Requiere atención")
        }
        return EagleLocalization.text(en: "Recovery points available", es: "Puntos de recuperación disponibles")
    }'''


def verify_guardian_source(root):
    source = (root / GUARDIAN).read_text()
    assert declaration(source, "    var pendingRecovery:") == PENDING_RECOVERY
    assert declaration(source, "    func statusTitle(") == STATUS_TITLE
    assert "pendingCheckpoint" not in source, "Guardian regained silent pending recovery errors"
    hero = declaration(source, "    private var systemHero:")
    assert hero.count("let needsAttention = guardian.invalidCheckpointCount > 0 || guardian.pendingRecovery.errorMessage != nil") == 1
    assert '!needsAttention\n                        ? EagleLocalization.text(en: "Verified", es: "Verificado")' in hero
    guardian_hero = declaration(source, "    private func guardianHero(")
    for snippet in (
        "let needsAttention = guardian.invalidCheckpointCount > 0 || pendingIssue != nil",
        'Text(needsAttention ? "BLOCKED" : hasDeferred',
        "guardian.statusTitle(hasPendingIssue: pendingIssue != nil)",
        "Text(pendingIssue ?? (!needsAttention",
    ):
        assert snippet in guardian_hero, "Guardian badge no longer exposes pending read errors: " + snippet
    visible_error = '''                guardianHero(pendingIssue: pending.errorMessage)

                if let issue = pending.errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(EagleLocalization.text(en: "Action needed", es: "Requiere atención"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text(issue).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                } else if let checkpoint = pending.checkpoint {
                    pendingCard(checkpoint)
                }'''
    assert source.count("let pending = guardian.pendingRecovery") == 1
    assert source.count(visible_error) == 1, "Guardian no longer renders the pending read error"
    return source


def once(source, old, new):
    assert source.count(old) == 1, "Recovery comparison boundary changed: " + old[:90]
    return source.replace(old, new, 1)


def verify_storage_source_changes(root):
    """Freeze the migration wiring separately from the earlier read guards."""
    previous = subprocess.check_output(["git", "show", f"{STORAGE_REFERENCE}:{VIEW}"], cwd=root, text=True)
    current = (root / VIEW).read_text()
    before_write_bounds = subprocess.check_output(
        ["git", "show", f"ad50e9e5:{VIEW}"], cwd=root, text=True
    )
    # The result sheet has its own one-shot restart guard, independent of recovery storage.
    result_view = declaration(current, "private struct CompleteStyleResultView: View {")
    restart_button = declaration(result_view, "                        if result.changedSystemArtwork {")
    projected_button = once(restart_button, """                                guard !hasRequestedRestart else { return }
                                hasRequestedRestart = true
                                mgr.respring()""", "                                mgr.respring()")
    projected_button = once(projected_button,
        "                            .controlSize(.large)\n                            .disabled(hasRequestedRestart)",
        "                            .controlSize(.large)")
    projected_view = once(result_view, restart_button, projected_button)
    projected_view = once(projected_view,
        "    @State private var hasRequestedRestart = false\n\n    var body: some View {",
        "\n    var body: some View {")
    current = once(current, result_view, projected_view)
    expected = previous
    for marker, fields in (
        ("final class CompleteStyleUndoStore {", (("finalURL", "lastChange"), ("pendingURL", "pendingChange"))),
        ("private final class CompletePasscodeOriginalStore {", (("fileURL", "originalPasscode"),)),
    ):
        old_class = declaration(previous, marker)
        old_fields = "\n".join("    private let " + name + ": URL" for name, _ in fields)
        old_init = declaration(old_class, "    private init()")
        replacement = "    private let storage = EagleStyleRecoveryStorage.shared\n\n"
        replacement += "\n\n".join(
            "    private var " + name + ": URL {\n"
            "        get throws { try storage.url(for: ." + record + ") }\n"
            "    }" for name, record in fields
        )
        replacement += "\n\n    private init() {}"
        new_class = once(old_class, old_fields + "\n\n" + old_init, replacement)
        if "UndoStore" in marker:
            new_class = once(new_class,
                "return try EagleStyleRecoveryFileReader.hasEntry(at: finalURL)",
                "return try storage.hasLastChange()")
        expected = once(expected, old_class, new_class)
    for marker in ("final class CompleteStyleUndoStore {", "private final class CompletePasscodeOriginalStore {"):
        actual = declaration(current, marker)
        old = declaration(before_write_bounds, marker)
        method_markers = (
            ("    func begin(", "    func commit(", "    func clear(", "    private func write(")
            if "UndoStore" in marker else ("    func saveIfNeeded(", "    func clear(")
        )
        projected = actual
        if "UndoStore" in marker:
            projected = once(
                projected,
                "    // Automatic cleanup may remove only the Pending created by this action.\n"
                "    // Guardian's explicit discard action uses the separate no-argument method.\n"
                + declaration(actual, "    func discardPending(ownedBy ") + "\n\n",
                "",
            )
        for method in method_markers:
            historical = "    func clear()" if method == "    func clear(" else method
            projected = once(projected, declaration(actual, method), declaration(old, historical))
        if "UndoStore" not in marker:
            projected = once(projected, declaration(actual, "    private struct DurableIdentity: Equatable {") + "\n\n", "")
            projected = once(projected, "    private var durableIdentity: DurableIdentity?\n", "")
            projected = once(projected, "\n\n" + declaration(actual, "    private func cachedIdentityMatches("), "")
            projected = once(projected, "\n\n" + declaration(actual, "    private func syncPublishedOriginal("), "")
            projected = once(projected, declaration(actual, "    private func hasRecord(") + "\n\n", "")
            projected = once(projected, "\n\n" + declaration(actual, "    private func verifyDirectory("), "")
        assert projected == declaration(expected, marker), \
            "Recovery storage wiring changed: " + marker + "\n" + "".join(difflib.unified_diff(
                declaration(expected, marker).splitlines(keepends=True), projected.splitlines(keepends=True)
            ))
    assert current.count('EagleAccessManager.shared.logmsg("(styles) Undo commit failed; Pending preserved:') == 2
    restore = declaration(current, "    func restoreOriginals()")
    assert restore.index("try wallpaperPathStorage.clear()") < restore.index("try CompleteStyleUndoStore.shared.clear()") < restore.index("setActiveStyle(name: nil"), (
        "Restore cleared Undo before verifying the wallpaper receipt"
    )
    assert current.count("var stoppedForUndo = false") == 2
    assert current.count('en: "Stopped because Eagle could not update Undo"') == 4
    assert current.count("discardPending(ownedBy: undoSnapshot.transactionID)") == 4
    assert current.count("discardPending(ownedBy: rescue.transactionID)") == 1
    assert "CompleteStyleUndoStore.shared.discardPending()" not in current
    assert "guard try Data(contentsOf: fileURL) == data" not in current
    assert declaration(current, "    func undoLastStyle()").count(
        "CompleteStyleRecoveryReads.validateLatestUndo()"
    ) == 1
    recovery = declaration(current, "private enum CompleteStyleRecoveryReads {")
    latest = declaration(recovery, "    static func validateLatestUndo()")
    assert latest.count("validatedRecords()") == 1 and "loadPending()" not in latest
    owned_discard = declaration(current, "    func discardPending(ownedBy ")
    assert owned_discard.count("validatedRecords()") == 1 and "loadPending()" not in owned_discard
    assert "CompleteStyleRecoveryReads.validateLatestUndo()" in declaration(
        current, "    func restoreOriginals()"
    ).split("        Task {", 1)[0]
    return previous


def verify_source_changes(root):
    verify_guardian_source(root)
    previous = subprocess.check_output(["git", "show", f"{REFERENCE}:{VIEW}"], cwd=root, text=True)
    current = verify_storage_source_changes(root)
    projected = current
    for marker, operations in (
        ("final class CompleteStyleUndoStore {", (
            ("    var hasSnapshot:", lambda old: '''    var hasSnapshot: Bool {
        do {
            return try EagleStyleRecoveryFileReader.hasEntry(at: finalURL)
        } catch {
            // Keep Undo available so its action can explain the read failure.
            return true
        }
    }'''),
            ("    func load()", lambda old: '''    func load() throws -> CompleteStyleUndoSnapshot? {
        try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: finalURL)
    }'''),
            ("    func loadPending()", lambda old: '''    func loadPending() throws -> CompleteStyleUndoSnapshot? {
        try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: pendingURL)
    }'''),
            ("    func discardPending()", lambda old: once(old, "{\n", "{\n" + VALIDATE_GUARD)),
            ("    func clear()", lambda old: once(old, "{\n", "{\n" + VALIDATE_GUARD)),
            ("    private func write(", lambda old: once(old, "        let encoder =", "        _ = try CompleteStyleRecoveryReads.validate()\n        let encoder =")),
        )),
        ("private final class CompletePasscodeOriginalStore {", (
            ("    func saveIfNeeded(", project_original_save),
            ("    func load()", lambda old: '''    func load() throws -> [CompleteStyleFileSnapshot]? {
        try EagleStyleRecoveryFileReader.read([CompleteStyleFileSnapshot].self, at: fileURL)
    }'''),
            ("    func clear()", lambda old: once(old, "{\n", "{\n" + VALIDATE_GUARD)),
        )),
    ):
        old_class = declaration(previous, marker)
        expected = old_class
        for method_marker, transform in operations:
            old_method = declaration(old_class, method_marker)
            expected = once(expected, old_method, transform(old_method))
        actual = declaration(current, marker)
        assert actual == expected, "Recovery store changed outside explicit read/error guards: " + marker
        projected = once(projected, actual, old_class)
    helper = '''@MainActor
private enum CompleteStyleRecoveryReads {
    @discardableResult
    static func validate() throws -> CompleteStyleUndoSnapshot? {
        let snapshot = try validateUndo()
        _ = try CompletePasscodeOriginalStore.shared.load()
        return snapshot
    }

    static func validateUndo() throws -> CompleteStyleUndoSnapshot? {
        let snapshot = try CompleteStyleUndoStore.shared.load()
        _ = try CompleteStyleUndoStore.shared.loadPending()
        return snapshot
    }
}

'''
    projected = once(projected, helper, "")
    old_undo = declaration(previous, "    func undoLastStyle()")
    expected_undo = once(old_undo,
        "        guard let snapshot = CompleteStyleUndoStore.shared.load() else {",
        '''        let loadedSnapshot: CompleteStyleUndoSnapshot?
        do {
            loadedSnapshot = try CompleteStyleRecoveryReads.validate()
        } catch {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Undo incomplete", es: "Deshacer incompleto"),
                message: error.localizedDescription,
                components: []
            )
            return
        }
        guard let snapshot = loadedSnapshot else {''')
    actual_undo = declaration(current, "    func undoLastStyle()")
    assert actual_undo[:actual_undo.index("        Task {")] == expected_undo[:expected_undo.index("        Task {")], (
        "Undo preflight error reporting changed"
    )
    projected = once(projected, actual_undo, old_undo)
    old_restore = declaration(previous, "    func restoreOriginals()")
    preflight = '''        do {
            try CompleteStyleRecoveryReads.validate()
        } catch {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta"),
                message: error.localizedDescription,
                components: []
            )
            return
        }

'''
    expected_restore = once(old_restore, "        isWorking = true\n", preflight + "        isWorking = true\n")
    tagged_catch = '''            } catch let error as EagleStyleRecoveryReadError {
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta"),
                    message: error.localizedDescription,
                    components: []
                )
                isWorking = false
                return
'''
    first_catch = expected_restore.index("            } catch {", expected_restore.index("CompletePasscodeStyleEngine.restoreOriginals()"))
    expected_restore = expected_restore[:first_catch] + tagged_catch + expected_restore[first_catch:]
    actual_restore = declaration(current, "    func restoreOriginals()")
    assert actual_restore[:actual_restore.index("        Task {")] == expected_restore[:expected_restore.index("        Task {")], (
        "Full restore preflight changed"
    )
    projected = once(projected, actual_restore, old_restore)
    old_engine = declaration(previous, "    static func restoreOriginals() throws -> Bool")
    new_engine = once(old_engine, "if let originals = CompletePasscodeOriginalStore.shared.load()", "if let originals = try CompletePasscodeOriginalStore.shared.load()")
    actual_engine = declaration(current, "    static func restoreOriginals() throws -> Bool")
    assert actual_engine == new_engine
    projected = once(projected, actual_engine, old_engine)
    # Visual presentation outside these recovery blocks has separate checks;
    # each recovery method is compared against its historic transformation here.
    assert actual_restore.index("try CompleteStyleRecoveryReads.validate()") < actual_restore.index("        Task {")
    assert actual_restore.index("catch let error as EagleStyleRecoveryReadError") < actual_restore.index("CompleteCardStyleEngine.restoreOriginal()")
    return previous


def verify_passcode_cleanup_source(root):
    current = (root / VIEW).read_text()
    store = declaration(current, "private final class CompletePasscodeOriginalStore {")
    clear = declaration(store, "    func clear(")
    assert "try CompleteStyleRecoveryReads.validateLatestUndo()" in clear
    assert "O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW" in clear
    assert "Darwin.unlinkat(directory, $0, 0)" in clear
    assert clear.count("verifyDirectory(directory, at: parent)") == 3
    assert "guard try !hasRecord(named: name, in: directory)" in clear
    assert "try?" not in clear
    entry = declaration(store, "    private func hasRecord(")
    assert "AT_SYMLINK_NOFOLLOW" in entry and "info.st_nlink == 1" in entry
    engine = declaration(current, "    static func restoreOriginals() throws -> Bool")
    assert engine.index("_ = try restoreSnapshot(originals)") < engine.index(
        "try CompletePasscodeOriginalStore.shared.clear()"
    )
    assert "throw CompleteStyleEngineError.passcodeOriginalCleanupFailed" in engine
    manager = declaration(current, "    func restoreOriginals()")
    assert manager.index("try CompleteStyleRecoveryReads.validateLatestUndo()") < manager.index("        Task {")
    assert manager.index("catch let error as EagleStyleRecoveryReadError") < manager.index(
        "catch CompleteStyleEngineError.passcodeOriginalCleanupFailed"
    ) < manager.index(
        "results.append(.init(component: .passcode, state: .failed, detail: error.localizedDescription))"
    ) < manager.index("CompleteCardStyleEngine.restoreOriginal()")
    assert "passcodeCleanupUncertain = true" in manager
    assert "if passcodeCleanupUncertain {" in manager
    assert "message: resultMessage" in manager
    assert manager.index("CompleteCardStyleEngine.restoreOriginal()") < manager.index(
        "CompleteWallpaperStyleEngine.removeTrackedDescriptors"
    )
    assert manager.index("var failed = results.contains { $0.state == .failed }") < manager.index(
        "if !failed {"
    ) < manager.index("try CompleteStyleUndoStore.shared.clear()")
    messages = (
        "Original digit images were verified, but cleanup of their recovery record did not finish. Retry Restore before applying another style.",
        "The digit images were restored, but cleanup of their recovery record needs another attempt. Eagle kept Undo. Card and wallpaper results are listed below.",
        "Passcode was already restored and verified",
    )
    assert all(message in current for message in messages)
    for language in ("Chinese", "Russian", "Vietnamese"):
        translations = (root / app_source_path(f"config/Eagle{language}Text.swift")).read_text()
        assert all(f'"{message}":' in translations for message in messages)


VALIDATE_GUARD = '''        do {
            _ = try CompleteStyleRecoveryReads.validate()
        } catch {
            return
        }
'''


def project_original_save(old):
    expected = once(old, "        let incoming = try validatedOriginals(files)\n", "        let incoming = try validatedOriginals(files)\n        _ = try CompleteStyleRecoveryReads.validateUndo()\n")
    old_read = '''        if fm.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL),
                  let existing = try? PropertyListDecoder().decode([CompleteStyleFileSnapshot].self, from: data) else {
                throw CompleteStyleEngineError.passcodeOriginalBackupFailed
            }'''
    return once(expected, old_read, '''        if let data = try EagleStyleRecoveryFileReader.readDataIfPresent(at: fileURL) {
            let existing = try EagleStyleRecoveryFileReader.decode([CompleteStyleFileSnapshot].self, from: data)''')


def main():
    root = Path(__file__).resolve().parents[1]
    verify_source_changes(root)
    verify_passcode_cleanup_source(root)
    view = (root / VIEW).read_text()
    for marker in ("    func undoLastStyle()", "    func restoreGuardianCheckpoint("):
        action = declaration(view, marker)
        assert "EagleLiveConfigurationController.shared.applyForScene(" in action
        assert "liveResults.contains { $0.state != .applied }" in action
        assert action.index("liveResults.contains { $0.state != .applied }") < action.index("if !failed {")
    undo = declaration(view, "    func undoLastStyle()")
    assert undo.index("try CompleteStyleUndoStore.shared.clear()") < undo.index("setActiveStyle(\n                    "), (
        "Undo marked the previous style active before verified recovery cleanup"
    )
    extracted = "import CryptoKit\nimport Darwin\nimport Foundation\n\n"
    for marker in ("final class CompleteStyleUndoStore {", "private final class CompletePasscodeOriginalStore {"):
        block = declaration(view, marker).replace("private final class", "final class", 1)
        block = once(block, "    private let storage = EagleStyleRecoveryStorage.shared\n", "")
        fields = ("finalURL", "pendingURL") if "UndoStore" in marker else ("fileURL",)
        for name in fields:
            block = once(block, declaration(block, "    private var " + name + ":"), "    private let " + name + ": URL")
        if "PasscodeOriginalStore" in marker:
            block = block.replace("        let url = try fileURL\n", "        let url = fileURL\n")
            block = block.replace(
                "guard let durableIdentity, let url = try? fileURL else { return false }",
                "guard let durableIdentity else { return false }\n        let url = fileURL"
            )
            block = block.replace("Darwin.fsync(", "Fixture.fsync(")
        if "UndoStore" in marker:
            block = once(block, "return try storage.hasLastChange()", "return try EagleStyleRecoveryFileReader.hasEntry(at: finalURL)")
            block = once(block, "[try pendingURL, try finalURL]", "[pendingURL, finalURL]")
        init = declaration(block, "    private init()")
        if "UndoStore" in marker:
            replacement = '''    private init() {
        finalURL = Fixture.root.appendingPathComponent("LastChange.plist")
        pendingURL = Fixture.root.appendingPathComponent("PendingChange.plist")
    }'''
        else:
            replacement = '''    private init() {
        fileURL = Fixture.root.appendingPathComponent("OriginalPasscode.plist")
    }'''
        block = once(block, init, replacement)
        assert "EagleStyleRecoveryStorage" not in block and "storage." not in block, "Fixture retained production storage"
        extracted += "@MainActor\n" + block + "\n\n"
    helper = declaration(view, "private enum CompleteStyleRecoveryReads {")
    extracted += "@MainActor\n" + once(helper, "private enum", "enum") + "\n\n"
    guardian = verify_guardian_source(root)
    extracted += "@MainActor final class GuardianReadHarness {\n    var invalidCheckpointCount = 0\n    var checkpointFailure = false\n"
    extracted += declaration(guardian, "    var pendingRecovery:") + "\n"
    extracted += declaration(guardian, "    func statusTitle(") + '''
    func makeCheckpoint(from snapshot: CompleteStyleUndoSnapshot, allowEmptyComponents: Bool) throws -> EagleGuardianCheckpoint {
        Fixture.require(allowEmptyComponents, "pending checkpoint rejects an empty component list")
        if checkpointFailure { throw CocoaError(.fileReadCorruptFile) }
        return EagleGuardianCheckpoint(previousName: snapshot.previousActiveName)
    }
}
'''
    extracted += "@MainActor enum RecoveryEngine {\n" + declaration(view, "    static func restoreOriginals() throws -> Bool") + '''
    static func basePath() -> String? { Fixture.baseCalls += 1; return Fixture.root.path }
    static func targetPaths(in path: String) -> [String: [String]] { ["0": [Fixture.file("0.png").path]] }
    static func read(_ path: String, maximumSize: Int) -> Data? {
        guard path == Fixture.file("0.png").path else { return nil }
        let data = try? Data(contentsOf: URL(fileURLWithPath: path))
        return data?.count == maximumSize ? data : nil
    }
    static func restoreSnapshot(_ files: [CompleteStyleFileSnapshot]) throws -> Int {
        try EagleStylePasscodeMutationJournal.shared.markActive()
        Fixture.primaryRestores += 1; return files.count
    }
}
'''
    restore_method = declaration(view, "    func restoreOriginals()")
    restore_method = once(restore_method, "try CompleteStyleUndoStore.shared.clear()", "try clearUndo()")
    extracted += "@MainActor final class RestoreFlowHarness {\n" + '''
    var isWorking = false
    var progress = 0.0
    var stage = ""
    var lastResult: CompleteStyleRunResult?
    var canUndo = true
    var failUndoClear = false
    let wallpaperPathStorage = FixtureWallpaperStorage()
    func reserveMutations(passcode: Bool, card: Bool) -> FixturePasscodeReservation? { FixturePasscodeReservation() }
    func forgetWallpaperPaths(_ paths: [String]) throws { try wallpaperPathStorage.forget(paths) }
    func clearUndo() throws {
        if failUndoClear { throw CocoaError(.fileWriteUnknown) }
        try CompleteStyleUndoStore.shared.clear()
    }
    func setActiveStyle(name: String?, packID: String?, visualPackID: String?) {
        Fixture.activeClears += 1
    }
''' + restore_method + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-recovery-read-fixture-") as directory:
        work = Path(directory)
        generated = work / "Stores.swift"; generated.write_text(extracted)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
            str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(root / app_source_path("EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift")),
            str(generated), str(root / "scripts/verify_style_recovery_reads.swift"), "-o", str(binary),
        ], check=True, timeout=120)
        scratch = work / "files"; scratch.mkdir()
        subprocess.run([str(binary), str(scratch)], check=True, timeout=60)
    print("PASS: exact recovery source boundaries; scratch stores/readers and simulated fallback only")


if __name__ == "__main__":
    main()
