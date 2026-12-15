#!/usr/bin/env python3
"""Run the real logger and Prepare bridge with checked actor boundaries.

The frozen pre-fix source must trap when the bridge calls log from a worker;
the current source must return with the file append complete. No native
kernel code, iOS process, app installation or IPA is exercised here.
"""

from pathlib import Path
import resource
import signal
import subprocess
import tempfile

from verify_eagle_diagnostic_single_owner import sink_bindings


ROOT = Path(__file__).resolve().parents[1]
LOGGER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift"
FILES = ROOT / "EagleSources/EagleAdapters/Diagnostics/EagleLogFiles.swift"
BRIDGE = ROOT / "EagleSources/classes/Logger.swift"
KEYS = ROOT / "EagleSources/EagleCore/Preferences/EaglePreferenceKeys.swift"
FIXTURE = ROOT / "scripts/verify_prepare_actor_boundary.swift"
SINK = ROOT / "EagleSources/EagleServices/Diagnostics/EagleDiagnosticSink.c"
BASE = "7f1e6051a82a6d033e30504ff994bbe27890949c"


def no_core_dump() -> None:
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def run(binary: Path, mode: str, directory: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(binary), mode, str(directory)], cwd=ROOT, capture_output=True,
        text=True, timeout=20, preexec_fn=no_core_dump,
    )


def compile_logger(logger: Path, binary: Path, *, strict: bool) -> str:
    args = [
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-enable-actor-data-race-checks", "-parse-as-library",
    ]
    if strict:
        args.append("-warnings-as-errors")
    args += [str(FILES), str(logger), str(BRIDGE), str(KEYS), str(FIXTURE)]
    if strict:
        # The current logger calls the production C owner; the historical
        # actor-trap reference predates it and remains compiled unchanged.
        bindings = binary.parent / "SinkBindings.swift"
        bindings.write_text(sink_bindings())
        sink_object = binary.parent / "DiagnosticSink.o"
        subprocess.run([
            "xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
            "-c", str(SINK), "-o", str(sink_object),
        ], cwd=ROOT, check=True, capture_output=True, text=True, timeout=60)
        args += [str(bindings), str(sink_object)]
    args += ["-o", str(binary)]
    result = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=90)
    assert result.returncode == 0, result.stderr
    return result.stderr


def main() -> None:
    baseline = subprocess.run(
        ["git", "show", f"{BASE}:EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift"],
        cwd=ROOT, capture_output=True, text=True, check=True,
    ).stdout
    assert "    func log(_ message: String) {" in baseline
    assert "    nonisolated func log(_ message: String) {" in LOGGER.read_text()
    with tempfile.TemporaryDirectory(prefix="eagle-prepare-actor-product-") as temporary:
        root = Path(temporary)
        old_logger = root / "EagleDiagnosticLogger.swift"
        old_logger.write_text(baseline)
        old_binary = root / "old"
        warnings = compile_logger(old_logger, old_binary, strict=False)
        assert "warning:" in warnings and "main actor-isolated" in warnings, warnings
        old_dir = root / "old-dir"
        old_dir.mkdir()
        old = run(old_binary, "worker", old_dir)
        assert old.returncode == -signal.SIGTRAP, (old.returncode, old.stderr)

        new_binary = root / "new"
        warnings = compile_logger(LOGGER, new_binary, strict=True)
        assert not warnings, warnings
        early = run(new_binary, "bootstrap", root)
        assert early.returncode == 0 and "BOOTSTRAP_RETURNED" in early.stdout, early
        assert "(eagle.prepare.log.bootstrap) before installation" in early.stderr, early
        for mode in ("worker", "orders"):
            directory = root / mode
            directory.mkdir()
            result = run(new_binary, mode, directory)
            assert result.returncode == 0, (mode, result.returncode, result.stderr)
            assert "PASS:" in result.stdout, (mode, result.stdout)
            print(result.stdout.strip())
    print("PASS: frozen checked-runtime worker traps; current bridge has no actor warnings")


if __name__ == "__main__":
    main()
