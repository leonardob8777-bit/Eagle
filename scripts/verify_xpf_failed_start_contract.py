#!/usr/bin/env python3
"""Pin the bundled XPF cleanup contract before callers stop a failed start.

This is binary inspection, not execution of the iOS dylib on a device. The
native caller fixtures cover ordering and retry behavior separately.
"""

import hashlib
from pathlib import Path
import re
import subprocess

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
LIBXPF = ROOT / "EagleSources/lib/libxpf.dylib"
SHA256 = "e87d0469bc542e1403531cf7d4f027335d514882c78b5a80cb750c5e6f310a30"


def symbol(assembly: str, name: str) -> str:
    match = re.search(rf"^{re.escape(name)}:\n(.*?)(?=^_[A-Za-z0-9_$]+:|\Z)",
                      assembly, re.MULTILINE | re.DOTALL)
    assert match, f"missing {name} disassembly"
    return match.group(1)


def check_callers() -> None:
    sources = (
        (ROOT / "EagleSources/kexploit/utils.m", "void init_offsets(void) {"),
        (ROOT / "EagleSources/kexploit/offsets.m", "bool verifykernoffsets(void) {"),
        (ROOT / "EagleSources/kexploit/offsets.m", "bool resolvekernoffsets(NSString *kcpath) {"),
        (ROOT / "EagleSources/kexploit/offsets.m", "uint64_t getmacprocenforceoff(void) {"),
    )
    for path, signature in sources:
        body = declaration(path.read_text(), signature)
        start = body.index("if (xpf_start_with_kernel_path(")
        failure = body[start:body.index("\n    }", start)]
        assert failure.index("xpf_get_error()") < failure.index("xpf_stop()"), signature
        assert failure.count("xpf_stop()") == 1, signature
        returned = re.search(r"^\s*return\b", failure, re.MULTILINE)
        assert returned and failure.index("xpf_stop()") < returned.start(), signature


def main() -> None:
    actual = hashlib.sha256(LIBXPF.read_bytes()).hexdigest()
    assert actual == SHA256, f"bundled libxpf changed ({actual}); re-audit its partial cleanup"

    for arch in ("arm64", "arm64e"):
        assembly = subprocess.check_output(
            ["xcrun", "otool", "-tvV", "-arch", arch, str(LIBXPF)],
            text=True, timeout=60,
        )
        start = symbol(assembly, "_xpf_start_with_kernel_path")
        stop = symbol(assembly, "_xpf_stop")

        # The entry stores the opened fd and mmap result in gXPF, then can
        # return an error without closing either resource itself.
        assert start.index("symbol stub for: _open") < start.index(
            "symbol stub for: _fstat") < start.index("symbol stub for: _mmap")
        assert "cmn\tx0, #0x1" in start and "b.eq" in start
        assert all(text in start for text in (
            "Failed to open kernelcache", "Failed to map kernelcache",
            "Failed to load kernel macho", "Failed to find kernel base",
            "Failed to find kernel entry point", "Failed to find kernel version",
        ))
        assert not any(name in start for name in ("bl\t_xpf_stop", "_close", "_munmap"))

        # A failed open writes -1, a failed map writes MAP_FAILED (-1).
        # stop guards its frees and fd close, and zeroes the global structure.
        assert "symbol stub for: _munmap" in stop
        assert "symbol stub for: _close" in stop
        assert "bl\t_fat_free" in stop
        assert "cbz\tx0" in stop and "tbnz\tw0, #0x1f" in stop
        assert ("movi.2d\tv0" in stop or "movi.16b\tv0" in stop)
        assert "str\tq0, [x8]" in stop

    check_callers()
    print("PASS: pinned arm64/arm64e libxpf partial cleanup and all four caller error paths")


if __name__ == "__main__":
    main()
