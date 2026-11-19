#!/usr/bin/env python3
"""Compare recovery value models with their frozen definitions, without stores."""
from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_style_recovery_reads import verify_source_changes


def main():
    root = Path(__file__).resolve().parents[1]
    view = app_source_path("views/styles/CompleteStylesView.swift")
    previous = subprocess.check_output(["git", "show", f"72efd79:{view}"], cwd=root, text=True)
    names = ("CompleteStyleFileSnapshot", "CompleteStyleUndoSnapshot")
    blocks = [declaration(previous, "struct " + name + ":") for name in names]
    expected_view = previous
    for block in blocks:
        assert expected_view.count(block + "\n\n") == 1
        expected_view = expected_view.replace(block + "\n\n", "", 1)
    extraction_reference = subprocess.check_output(["git", "show", f"4b4b810:{view}"], cwd=root, text=True)
    assert extraction_reference == expected_view, "Frozen extraction changed beyond the two model declarations"
    # This helper also checks the separate 397c8c9-to-current storage wiring.
    assert verify_source_changes(root) == extraction_reference, "Current recovery read/storage boundaries differ from the checked extraction references"
    model = root / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")
    expected = "import Foundation\n\n" + "\n\n".join("nonisolated " + block for block in blocks) + "\n"
    assert model.read_text() == expected, "Recovery model fields or declaration metadata changed"
    frozen = "import Foundation\n\n" + "\n\n".join(blocks) + "\n"
    for name in names:
        frozen = re.sub(r"\b" + name + r"\b", "Reference" + name, frozen)
    with tempfile.TemporaryDirectory(prefix="eagle-recovery-models-") as directory:
        work = Path(directory)
        reference = work / "Reference.swift"
        reference.write_text(frozen)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(model), str(reference), str(root / "scripts/verify_style_recovery_models.swift"),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)
    print("PASS: exact view/model extraction, frozen reference and temporary binaries removed; no stores or native operations")


if __name__ == "__main__":
    main()
