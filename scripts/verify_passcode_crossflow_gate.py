#!/usr/bin/env python3
"""Exercise the production Passcode gate and verify both UI flows reserve it."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
manager_source = (ROOT / app_source_path("EagleServices/Passcode/EaglePasscodeThemeManager.swift")).read_text()
view_source = (ROOT / app_source_path("views/tweaks/passcode/PasscodeView.swift")).read_text()
styles_source = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        assert end < len(source), f"Unbalanced declaration: {marker}"
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


gate = declaration(manager_source, "final class EaglePasscodeOperationGate")
assert "@MainActor\nfinal class EaglePasscodeOperationGate" in manager_source
assert "guard activeToken == token else { return }" in gate
assert "private var activeToken: UUID?" in gate

for method in ("func applyTheme()", "func restoreTheme()"):
    body = declaration(view_source, method)
    assert body.index("EaglePasscodeOperationGate.shared.begin()") < body.index(
        "DispatchQueue.global(qos: .userInitiated).async"
    ), f"{method} must reserve before its background queue"
    assert body.index("defer {") < body.index("EaglePasscodeOperationGate.shared.end(passcodeToken)")
    assert body.count("EaglePasscodeOperationGate.shared.end(passcodeToken)") == 1

style_cases = (
    ("func apply(selection: CompleteStyleSelection, sceneToken: UUID? = nil)", "passcode: selection.passcodePack != nil"),
    ("func apply(custom selection: CompleteCustomStyleSelection)", "passcode: selection.passcodeImages != nil"),
    ("func undoLastStyle()", "passcode: snapshot.changedComponents.contains(CompleteStyleComponent.passcode.rawValue)"),
    ("func restoreOriginals()", "passcode: true"),
)
for method, condition in style_cases:
    body = declaration(styles_source, method)
    assert condition in body, f"{method} lost its conditional Passcode reservation"
    assert body.index("reserveMutations(") < body.index("isWorking = true") < body.index("Task {")
    assert "defer { reservations.release() }" in body
guardian_entry = declaration(styles_source, "func restoreGuardianCheckpoint(_ source: EagleGuardianRestoreSource)")
guardian_restore = declaration(styles_source, "private func beginVerifiedGuardianRestore(")
assert guardian_entry.index("await EagleGuardianIO.shared.verify(source)") < guardian_entry.index(
    "beginVerifiedGuardianRestore(verified.snapshot"
)
assert "passcode: !target.passcodeFiles.isEmpty" in guardian_restore
assert guardian_restore.index("reserveMutations(") < guardian_restore.index("Task {")
assert "defer { reservations.release() }" in guardian_restore
assert "reservations.release()\n            lastResult" in declaration(
    styles_source, "func restoreOriginals()"
), "Restore validation error must release its reservation"

fixture = """import Foundation
@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
""" + gate + "\n" + (ROOT / "scripts/verify_passcode_crossflow_gate.swift").read_text()

with tempfile.TemporaryDirectory(prefix="eagle-passcode-crossflow-") as directory:
    source = Path(directory) / "fixture.swift"
    executable = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), "-o", str(executable),
    ], check=True, timeout=75)
    subprocess.run([str(executable)], check=True, timeout=15)
