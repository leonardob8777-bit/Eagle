#!/usr/bin/env python3
"""Check the real Battery Aura Restore notice against native count semantics."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


repo = Path(__file__).resolve().parents[1]
view = (repo / app_source_path("views/new/BatteryAuraView.swift")).read_text()
native = (repo / app_source_path("kexploit/pe/rc.m")).read_text()
report = declaration(view, "nonisolated enum BatteryAuraRestoreFeedback")
restore = declaration(native, "static bool eagle_battery_restore_view(")
transaction = declaration(native, "int eagle_set_battery_aura(")
assert "return classRestored;" in restore, "Native Restore receipt semantics changed"
assert "if (eagle_battery_restore_view(proc, batteryViews[index])) restored++;" in transaction
assert "return restored;" in transaction, "Native count semantics changed"
assert "if result > 0 {" in view and "self.message(for: result)" in view
assert "? (BatteryAuraRestoreFeedback.message(" in view
assert "for: result," in view and "?? self.message(for: result))" in view
assert "The original system battery colors were restored." not in view


def run_fixture(source: str, work: Path, label: str) -> subprocess.CompletedProcess[str]:
    generated = work / f"{label}.swift"
    generated.write_text("import Foundation\n" + source + "\n" +
                         (repo / "scripts/verify_battery_aura_restore_feedback.swift").read_text())
    binary = work / label
    compiled = subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
         "-warnings-as-errors", "-parse-as-library", str(generated), "-o", str(binary)],
        capture_output=True, text=True, timeout=55,
    )
    assert compiled.returncode == 0, compiled.stderr[-3000:]
    return subprocess.run([str(binary)], capture_output=True, text=True, timeout=20)


with tempfile.TemporaryDirectory(prefix="eagle-battery-restore-feedback-") as directory:
    work = Path(directory)
    result = run_fixture(report, work, "production")
    assert result.returncode == 0, result.stderr[-3000:]
    print(result.stdout.strip(), flush=True)
    mutations = {
        "zero-as-success": ("processedViews > 0", "processedViews >= 0"),
        "false-color-proof": ("did not read back their original colors", "verified their original colors"),
        "loss-of-count": (r"Battery views processed by Restore: \(processedViews).",
                          "Battery views processed by Restore: 0."),
    }
    for name, (old, new) in mutations.items():
        assert report.count(old) == 1, f"Mutation boundary changed: {name}"
        changed = report.replace(old, new, 1)
        assert run_fixture(changed, work, name).returncode != 0, name
    print("PASS: three false-success report mutations rejected")
