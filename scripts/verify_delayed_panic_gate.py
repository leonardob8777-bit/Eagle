#!/usr/bin/env python3
"""Execute the production delayed panic guard with a short test timer."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    source = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
    assert source.count("private var prepareEngineGeneration = UUID()") == 1
    install = declaration(source, "func installPrepareEngine(")
    panic = declaration(source, "func panic()")
    assert install.count("prepareEngineGeneration = UUID()") == 1
    assert panic.count(".now() + 5") == 1
    fixture = (root / "scripts/verify_delayed_panic_gate.swift").read_text()
    fixture = fixture.replace("/*INSTALL_METHOD*/", install)
    fixture = fixture.replace("/*PANIC_METHOD*/", panic.replace(".now() + 5", ".now() + 0.03"))
    with tempfile.TemporaryDirectory(prefix="eagle-panic-gate-") as directory:
        swift = Path(directory) / "Fixture.swift"
        binary = Path(directory) / "verify"
        swift.write_text(fixture)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(swift), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
