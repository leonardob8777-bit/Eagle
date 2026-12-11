#!/usr/bin/env python3
"""Check that an in-flight custom media effect cannot be silently dismissed.

This is a source contract for SwiftUI presentation and result delivery. It
does not run a SpringBoard operation or prove the effect on a device.
"""

from pathlib import Path

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/new/EagleCustomMediaView.swift")).read_text()
body = view[view.index("    var body: some View {"):view.index("    private var systemEffectSection:")]
# The bottom apply bar now sits on the scroll view itself (a visual change), so the
# toolbar block runs up to the delete dialog instead.
toolbar = body[body.index("        .toolbar {"):body.index("        .confirmationDialog(")]
done = toolbar[toolbar.index('Button(EagleLocalization.text(en: "Done", es: "Listo"))') :]

assert done.index("guard !importing && !applying else { return }") < done.index("dismiss()")
assert ".disabled(importing || applying)" in done
assert toolbar.count(".interactiveDismissDisabled(importing || applying)") == 1

for method_name, executor_name in (
    ("applySelected", "applyCustom"),
    ("restoreOriginal", "restore"),
):
    method = declaration(view, f"    private func {method_name}()")
    assert f"Executor.shared.{executor_name}(" in method
    assert method.count(
        "EagleNotifications.shared.result(result.0, title: title, message: result.1)"
    ) == 1
    assert method.index("applying = false") < method.index("EagleNotifications.shared.result(")

on_disappear = body[body.index("        .onDisappear {") : body.index("\n        }", body.index("        .onDisappear {"))]
assert "playback.stop()" in on_disappear
assert ".cancel()" not in on_disappear

import_method = declaration(view, "    private func importSelection(")
saved_result = import_method[import_method.index("let asset = try await library.importItem("):]
assert "try Task.checkCancellation()" not in saved_result
assert "guard isVisible else {" in saved_result
assert "EagleNotifications.shared.result(true, title: title, message: savedMessage)" in saved_result

print("PASS: Done and swipe are blocked during import/Apply/Restore; committed results remain visible after dismissal")
