#!/usr/bin/env python3
"""Reproduce the checked-actor hazard in the frozen pre-fix log method.

This is a language/runtime lab, not a device or full-app test. It extracts the
historical EagleDiagnosticLogger.log implementation and invokes it through the
same nonisolated global-logger call shape as the old kernelcache capture.
The product candidate and its green fixture are checked separately by
verify_prepare_actor_boundary.py.
"""

from pathlib import Path
import resource
import signal
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REFERENCE = "7f1e6051a82a6d033e30504ff994bbe27890949c"


def historical_source(path: str) -> str:
    return subprocess.run(
        ["git", "show", f"{REFERENCE}:{path}"], cwd=ROOT,
        check=True, capture_output=True, text=True, timeout=30,
    ).stdout


def declaration(source: str, marker: str) -> str:
    assert source.count(marker) == 1, f"Expected one declaration: {marker}"
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        assert end < len(source), "Unbalanced declaration"
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def prevent_core_dump() -> None:
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def main() -> None:
    logger = historical_source("EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift")
    capture = historical_source("EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift")
    method = declaration(logger, "    func log(_ message: String) {")
    assert "DispatchQueue.main.async" in method
    assert "appendtofile([message])" in method and "emit(message)" in method
    assert capture.count("globallogger.log(") == 16
    assert "private nonisolated struct EagleDarkSwordKernelCacheCapture" in capture

    fixture = f"""import Foundation

class EagleDiagnosticLogger {{
    var logs: [String] = []
    var lastmessage: String?
    var repeatCount = 0
    var lastwasdivider = false
    var pendingdivider = false
    let nobullshitkey = "disableLogDividers"

    func divider() {{}}
    func trimVisibleLogs() {{}}
    func appendtofile(_ lines: [String]) {{ print("FILE_APPEND") }}
    func emit(_ message: String) {{ print("EMIT") }}

{method}
}}

let globallogger = EagleDiagnosticLogger()

nonisolated func captureWorkerCall() {{
    globallogger.log("kernelcache capture")
}}

if CommandLine.arguments.contains("--worker") {{
    DispatchQueue.global(qos: .userInitiated).async {{
        captureWorkerCall()
        exit(0)
    }}
    dispatchMain()
}} else {{
    globallogger.log("main actor control")
    print("MAIN_CONTROL_OK")
}}
"""

    with tempfile.TemporaryDirectory(prefix="eagle-prepare-actor-") as temporary:
        source = Path(temporary) / "fixture.swift"
        binary = Path(temporary) / "fixture"
        unchecked_binary = Path(temporary) / "fixture-unchecked"
        source.write_text(fixture)
        unchecked_compilation = subprocess.run(
            ["xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
             str(source), "-o", str(unchecked_binary)],
            capture_output=True, text=True, timeout=90,
        )
        assert unchecked_compilation.returncode == 0, unchecked_compilation.stderr
        unchecked_worker = subprocess.run(
            [str(unchecked_binary), "--worker"], capture_output=True, text=True, timeout=10,
            preexec_fn=prevent_core_dump,
        )
        assert unchecked_worker.returncode == 0, unchecked_worker
        assert "FILE_APPEND" in unchecked_worker.stdout and "EMIT" in unchecked_worker.stdout

        compilation = subprocess.run(
            ["xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
             "-enable-actor-data-race-checks", str(source), "-o", str(binary)],
            capture_output=True, text=True, timeout=90,
        )
        assert compilation.returncode == 0, compilation.stderr
        assert "warning:" in compilation.stderr, compilation.stderr

        control = subprocess.run(
            [str(binary)], capture_output=True, text=True, timeout=10,
            preexec_fn=prevent_core_dump,
        )
        assert control.returncode == 0 and "MAIN_CONTROL_OK" in control.stdout, control

        worker = subprocess.run(
            [str(binary), "--worker"], capture_output=True, text=True, timeout=10,
            preexec_fn=prevent_core_dump,
        )
        assert worker.returncode == -signal.SIGTRAP, (
            f"Expected actor-check SIGTRAP, got {worker.returncode}: {worker.stderr}"
        )

    print("PASS: unchecked worker logs; extracted method runs on main; checked worker traps")
    print("Scope: Swift checked-actor fixture only; Eagle Release/device outcome untested")


if __name__ == "__main__":
    main()
