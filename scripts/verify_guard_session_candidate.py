#!/usr/bin/env python3
"""Exercise the isolated EXC_GUARD session owner and inventory active routes."""

from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "scripts/verify_guard_session_candidate.c"
REMOTE = ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m"
THREAD = ROOT / "EagleSources/kexploit/TaskRop/thread.m"


def main() -> None:
    remote = REMOTE.read_text()
    thread = THREAD.read_text()
    assert len(re.findall(r"\binjectguardexc\s*\(", remote)) == 4
    assert len(re.findall(r"\bclearguardexc\s*\(", remote)) == 7
    assert 'strcmp(process, "launchd") == 0 ? 8 : 1' in remote
    assert "rc_ios16_propagate_guard_ast_to_observed_cpu" in remote
    assert "rc_ios16_clear_guard_ast_from_cpu" in remote
    assert re.search(
        r"#define\s+RC_IOS16_OFF_THREAD_MACHINE_CPUDATAP\s+0x140\b", remote
    )
    assert "ds_kread64(thread + RC_IOS16_OFF_THREAD_MACHINE_CPUDATAP)" in remote
    assert "EagleGuardSessionCandidate.h" not in remote + thread
    assert "EagleGuardReceiptCandidate.h" not in remote + thread
    assert "bool injectguardexc(uint64_t thread, uint64_t code)" in thread
    assert "void clearguardexc(uint64_t thread)" in thread

    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    common = ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic"]
    with tempfile.TemporaryDirectory(prefix="eagle-guard-session-") as temporary:
        binary = Path(temporary) / "session"
        sanitized = Path(temporary) / "session-sanitized"
        subprocess.run([*common, str(SOURCE), "-o", str(binary)],
                       check=True, timeout=45)
        subprocess.run([str(binary)], check=True, timeout=20)
        subprocess.run([*common, "-fsanitize=address,undefined",
                        "-fno-omit-frame-pointer", str(SOURCE),
                        "-o", str(sanitized)], check=True, timeout=45)
        subprocess.run([str(sanitized)], check=True, timeout=20)
        subprocess.run([*common, "-target", "arm64e-apple-ios16.0",
                        "-isysroot", sdk, "-fsyntax-only", str(SOURCE)],
                       check=True, timeout=45)
    print("PASS: active 4 inject/7 clear inventory; lab session is not wired to production")
    print("PASS: session fixture on macOS, ASan/UBSan and iPhoneOS arm64e syntax")


if __name__ == "__main__":
    main()
