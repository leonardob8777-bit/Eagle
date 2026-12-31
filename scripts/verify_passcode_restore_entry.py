#!/usr/bin/env python3
"""Check the visible passcode restore flow and its explicit result state.

The manager's backup/readback behavior is covered by the passcode restore tests.
This check protects the screen wiring that lets a user reach that behavior.
"""

from pathlib import Path

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
view = (ROOT / app_source_path("views/tweaks/passcode/PasscodeView.swift")).read_text()


def between(source: str, start: str, end: str) -> str:
    assert source.count(start) == 1, (start, source.count(start))
    left = source.index(start)
    right = source.index(end, left + len(start))
    return source[left:right]


bar = between(view, "    private func actionBar(", "    private var notice: some View {")
assert "} bar: {\n            actionBar(for: chosen)" in view
assert "EagleApplyBar(ready: access.isReady || isunsupported())" in bar
assert bar.index("if access.isReady {") < bar.index("showRestoreConfirmation = true")
assert "mode == .create && !selectedKeys.isEmpty" in bar  # Apply may be hidden; Restore stays visible once prepared.
assert bar.index("} else if applies {") < bar.index("applyTheme()") < bar.index("showRestoreConfirmation = true")
assert 'en: "Restore saved digit images"' in bar
assert "showRestoreConfirmation = true" in bar
assert ".disabled(processing || passcodeThemeManager.isApplying)" in bar
assert '.accessibilityIdentifier("eagle-passcode-restore-original")' in bar
assert bar.index("showRestoreConfirmation = true") < bar.index(".accessibilityIdentifier")

dialog = between(view, ".confirmationDialog(", ".fileImporter(")
assert 'en: "Restore saved digit images?"' in dialog
assert "isPresented: $showRestoreConfirmation" in dialog
assert "titleVisibility: .visible" in dialog
assert "role: .destructive" in dialog
assert ") { restoreTheme() }" in dialog
assert 'en: "Restore saved digit images"' in dialog
assert 'en: "This restores the saved image for each digit. If you used Styles before those backups were made, a Styles theme may reappear. Your passcode number stays the same."' in dialog
assert view.count("restoreTheme()") == 2  # Declaration and confirmed action only.

restore = between(view, "    func restoreTheme() {", "    private func showStatus(")
assert "guard !processing && !passcodeThemeManager.isApplying else { return }" in restore
assert "styleLoadID = UUID()" in restore  # Invalidate an earlier gallery download.
assert "guard access.isReady else" in restore
assert "passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets)" in restore
assert "EaglePasscodeTargets.discoverBounded(" in restore
assert "recoverableEmpty: { passcodeThemeManager.canRecoverEmptyTarget($0) }" in restore
assert "access.acceptsCache(basePath, forRestore: true)" in restore
assert "access.restoreCachePath(record: access.record)" in restore
assert 'en: "Restore saved digit images"' in restore
assert 'en: "Saved digit images restored and verified. Reload the interface, then check their appearance on the device."' in restore
assert "visualReloadPending = true" in restore
assert "stage=files.verified action=restore files=" in restore
assert "readback=matched reloadPending=1 visibleEffect=unverified" in restore
assert restore.index("passcodeThemeManager.restoreAll(") < restore.index("visualReloadPending = true")
assert 'stage=failed action=restore reloadPending=0' in restore
assert "keepVisible: true" in restore
assert "failed: true, keepVisible: true" in restore

apply = between(view, "    func applyTheme() {", "    func restoreTheme() {")
assert "styleLoadID = UUID()" in apply
assert "EaglePasscodeTargets.discoverBounded(at: basePath)" in apply
assert 'en: "Digit image files written and verified. Reload the interface, then check their appearance on the device."' in apply
assert "stage=files.verified action=apply files=" in apply
assert "readback=matched reloadPending=1 visibleEffect=unverified" in apply
assert apply.index("passcodeThemeManager.applyImage(") < apply.index("visualReloadPending = true")

reload = between(view, "    private func requestVisualReload() {", "    private func showStatus(")
assert "guard visualReloadPending, !reloadOptionsInFlight, !processing, !passcodeThemeManager.isApplying," in reload
assert "!EaglePasscodeOperationGate.shared.isBusy, access.isReady else { return }" in reload
assert "access.requestVisualReload(operationID: operationID)" in reload
assert "visualReloadPending = false" not in reload, "Opening or cancelling a menu cannot verify the visible result"
assert view.count("requestVisualReload()") == 2, "Only explicit confirmation may request reload options"
reload_dialog = between(view, '.alert(EagleLocalization.text(en: "Open reload options?"', '.modifier(EagleGalleryOrder(kind: .passcode')
assert 'en: "Open options"' in reload_dialog
assert "isPresented: $showVisualReloadConfirmation" in reload_dialog
assert "requestVisualReload()" in reload_dialog
assert 'role: .cancel) {}' in reload_dialog

use_style = between(view, "    private func useStyle(", "    func handleFileImport(")
assert "let requestID = UUID()" in use_style
assert "styleLoadID = requestID" in use_style
assert "let url = try await styleGallery.downloadAndImport(theme)" in use_style
assert "guard styleLoadID == requestID, !processing && !passcodeThemeManager.isApplying else { return }" in use_style
assert use_style.index("let url = try await") < use_style.index("guard styleLoadID == requestID,") < use_style.index("importPassthmFile(url: url,")
assert "catch {\n            guard styleLoadID == requestID else { return }" in use_style

status = between(view, "    private func showStatus(", "\n}\n\nstruct PasscodeKeyButton")
assert "statusIsError = failed" in status
assert "EagleNotifications.shared.result(!failed," in status
assert 'statusMessage = keepVisible || message.contains("\\n") || message.hasSuffix("…") ? message : ""' in status
assert status.index("EagleNotifications.shared.result(!failed,") < status.index("statusMessage = keepVisible")
assert "PasscodeStatusBanner(message: statusMessage, isError: statusIsError) { statusMessage = \"\" }" in view
assert "showStatus(access.isAlternativeSelected ? EagleLocalization.text(" in restore
assert "keepVisible: true" in restore
assert 'hasPrefix("Error")' not in view
assert '"Restore original digits"' not in view
assert '"The original digits were restored."' not in view

for language in ("Chinese", "Russian", "Vietnamese"):
    translations = (ROOT / app_source_path(f"config/Eagle{language}Text.swift")).read_text()
    for key in (
        "Restore saved digit images?",
        "Restore saved digit images",
        "This restores the saved image for each digit. If you used Styles before those backups were made, a Styles theme may reappear. Your passcode number stays the same.",
        "Saved digit images restored.",
        "Error:",
    ):
        assert f'"{key}": "' in translations, (language, key)

print("PASS: visible passcode restore, confirmation, verified files/reload-pending distinction, explicit-only reload and translations")
