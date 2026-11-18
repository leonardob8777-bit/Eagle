#!/usr/bin/env python3
"""Compare the complete live-icon handler using controlled queues and fake sessions."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    path = app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")
    previous = subprocess.check_output(["git", "show", "b8fff85:lara/classes/tweaks/darkboard/IconThemeManager.swift"], cwd=root, text=True)
    current = (root / path).read_text()
    fixture = (root / "scripts/verify_live_icon_workflow.swift").read_text()
    for name, source in (("ReferenceHost", previous), ("CurrentHost", current)):
        method = declaration(source, "    func applyLiveIcons(")
        # These are the only runtime substitutions. Queue operations are
        # recorded and drained serially; UUID creation becomes deterministic.
        # Guards, metadata reads, errors, progress and result handling are the
        # exact production method. Native calls resolve to the fixture below.
        assert method.count("DispatchQueue.main.async") == 4
        assert method.count("DispatchQueue.global(qos: .userInitiated).async") == 1
        assert method.count("UUID().uuidString") == 1
        method = method.replace("DispatchQueue.", "FixtureQueues.")
        method = method.replace("UUID().uuidString", '"fixture-token"', 1)
        fixture += "\n@MainActor extension " + name + " {\n" + method + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-live-icon-workflow-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / app_source_path("EagleCore/Access/EagleLiveIconAccess.swift")),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
