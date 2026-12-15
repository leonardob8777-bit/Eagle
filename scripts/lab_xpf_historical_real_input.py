#!/usr/bin/env python3
"""Run historical XPF's real C entry on synthetic Mach-O files in macOS.

The iOS dylib shipped by Eagle is only inspected statically. A supplied
historical source checkout is built outside Eagle; no replacement is bundled.
"""

import argparse
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SHIPPED = ROOT / "EagleSources/lib/libxpf.dylib"
PROBE = ROOT / "scripts/fixtures/xpf_shipped_fd_link_probe.c"
SHIPPED_SHA256 = "e87d0469bc542e1403531cf7d4f027335d514882c78b5a80cb750c5e6f310a30"
SOURCE_COMMIT = "ae75f785408f0ed9a7d8bdaa677023c9573fde90"
CHOMA_COMMIT = "b1a4f2debf2aff70edc2825c5cfbd05926d7fc18"
HEADER_SIZE = 32


def run(*args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, text=True, timeout=90).strip()


def check_shipped_binary():
    assert hashlib.sha256(SHIPPED.read_bytes()).hexdigest() == SHIPPED_SHA256
    exports = run("xcrun", "llvm-objdump", "--macho", "--exports-trie",
                  "--arch=arm64e", str(SHIPPED))
    for name in ("_gXPF", "_xpf_start_with_kernel_path", "_xpf_stop"):
        assert re.search(rf"\b{re.escape(name)}\b", exports), name
    assert "_xpf_start_with_kernel_fd" not in exports
    headers = run("xcrun", "llvm-objdump", "--macho", "--private-headers",
                  "--arch=arm64e", str(SHIPPED))
    assert re.search(r"cmd LC_BUILD_VERSION\s+cmdsize \d+\s+platform ios\b", headers)
    assembly = run("xcrun", "llvm-objdump", "--macho", "--disassemble",
                   "--arch=arm64e", str(SHIPPED))
    start = assembly.split("_xpf_start_with_kernel_path:\n", 1)[1].split("\n_", 1)[0]
    stop = assembly.split("_xpf_stop:\n", 1)[1].split("\n_", 1)[0]
    calls = [start.index(token) for token in
             ("mov\tw1, #0x0", "symbol stub for: _open",
              "str\tw0, [x8, #0x388]", "symbol stub for: _fstat",
              "symbol stub for: _mmap")]
    assert calls == sorted(calls), "shipped XPF no longer stores opened FD before mmap"
    assert "symbol stub for: _close" in stop
    assert "str\tq0, [x8]" in stop, "xpf_stop no longer zeroes global state"
    try:
        ctypes.CDLL(str(SHIPPED))
    except OSError as error:
        assert "incompatible platform" in str(error) and "iOS" in str(error)
    else:
        raise AssertionError("macOS unexpectedly loaded the shipped iOS dylib")
    with tempfile.TemporaryDirectory(prefix="eagle-xpf-shipped-link-") as temp:
        linked = Path(temp) / "fd-link-probe.dylib"
        subprocess.run([
            "xcrun", "--sdk", "iphoneos", "clang", "-arch", "arm64e",
            "-miphoneos-version-min=16.0", "-dynamiclib",
            "-I", str(ROOT / "EagleSources/headers"),
            "-I", str(ROOT / "EagleSources/lib/choma"),
            str(PROBE), "-L", str(SHIPPED.parent), "-lxpf",
            "-o", str(linked),
        ], check=True, timeout=60)
        assert "arm64e" in run("file", str(linked))
        assert "@executable_path/Frameworks/libxpf.dylib" in run(
            "xcrun", "otool", "-L", str(linked)
        )
        assert "_gXPF" in run("nm", "-u", str(linked))
    print("PASS: shipped arm64e XPF exports path-only entry and links an FD receipt")


def check_source(source: Path):
    source = source.resolve()
    assert run("git", "rev-parse", "HEAD", cwd=source) == SOURCE_COMMIT
    assert run("git", "rev-parse", "HEAD", cwd=source / "external/ChOma") == CHOMA_COMMIT
    assert not run("git", "status", "--porcelain", "--untracked-files=no", cwd=source)
    assert not run("git", "status", "--porcelain", "--untracked-files=no",
                   cwd=source / "external/ChOma")
    license_text = (source / "LICENSE.md").read_text()
    assert "MIT License" in license_text
    subprocess.run(["make", "output/macos/libxpf.dylib"], cwd=source,
                   check=True, timeout=180, stdout=subprocess.DEVNULL)
    dylib = source / "output/macos/libxpf.dylib"
    assert "dynamically linked shared library arm64" in run("file", str(dylib))
    return dylib


def macho(marker: int):
    # An ARM64 Mach-O header with no load commands. Historical XPF opens and
    # maps it, then returns a controlled "Failed to find kernel base" error.
    return struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 0, 0, 0, marker)


def create(path: Path, data: bytes):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        assert os.write(fd, data) == len(data)
        os.fsync(fd)
    finally:
        os.close(fd)


def identity(path: Path):
    info = path.stat(follow_symlinks=False)
    return (info.st_dev, info.st_ino)


def xpf_opened(dylib: Path, path: Path, expected: bytes, expected_identity):
    lib = ctypes.CDLL(str(dylib))
    lib.xpf_start_with_kernel_path.argtypes = [ctypes.c_char_p]
    lib.xpf_start_with_kernel_path.restype = ctypes.c_int
    lib.xpf_get_error.restype = ctypes.c_char_p
    assert lib.xpf_start_with_kernel_path(os.fsencode(path)) == -1
    fd = ctypes.c_int.in_dll(lib, "gXPF").value
    assert fd >= 0
    opened = os.fstat(fd)
    assert (opened.st_dev, opened.st_ino) == expected_identity
    assert opened.st_size == HEADER_SIZE
    assert os.pread(fd, HEADER_SIZE, 0) == expected
    assert lib.xpf_get_error() == b"Failed to find kernel base"
    lib.xpf_stop()
    try:
        os.fstat(fd)
    except OSError as error:
        assert error.errno == errno.EBADF
    else:
        raise AssertionError("xpf_stop left the descriptor open")


def clone_from_fd(source_fd: int, destination_dir: Path):
    libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
    clone = libc.fclonefileat
    clone.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint32]
    clone.restype = ctypes.c_int
    dir_fd = os.open(destination_dir, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        if clone(source_fd, dir_fd, b"snapshot", 0) != 0:
            code = ctypes.get_errno()
            raise OSError(code, os.strerror(code))
    finally:
        os.close(dir_fd)


def exercise_case(dylib: Path, case: str):
    with tempfile.TemporaryDirectory(prefix="eagle-xpf-real-input-") as temp:
        root = Path(temp)
        public = root / "Documents"
        private = root / "Library"
        public.mkdir(mode=0o700)
        private.mkdir(mode=0o700)
        active = public / "active"
        original = macho(0xA1)
        replacement = macho(0xB2)
        create(active, original)
        opened_before = os.open(active, os.O_RDONLY | os.O_NOFOLLOW)
        try:
            original_identity = identity(active)
            assert (os.fstat(opened_before).st_dev,
                    os.fstat(opened_before).st_ino) == original_identity
            if case == "normal":
                xpf_opened(dylib, active, original, original_identity)
            elif case == "name-swap":
                parked = public / "parked"
                transient = public / "transient"
                create(transient, replacement)
                replacement_identity = identity(transient)
                # Preflight above observed A; substitute B only for XPF's open.
                active.rename(parked)
                transient.rename(active)
                xpf_opened(dylib, active, replacement, replacement_identity)
                # A postflight of the public name sees A again, yet XPF's
                # retained descriptor identified B before xpf_stop.
                active.rename(transient)
                parked.rename(active)
                assert identity(active) == original_identity
            elif case == "fd-snapshot":
                clone_from_fd(opened_before, private)
                snapshot = private / "snapshot"
                snapshot_identity = identity(snapshot)
                assert snapshot_identity != original_identity
                assert snapshot.read_bytes() == original
                parked = public / "parked"
                active.rename(parked)
                create(active, replacement)
                writer = os.open(parked, os.O_WRONLY | os.O_NOFOLLOW)
                try:
                    assert os.pwrite(writer, macho(0xC3), 0) == HEADER_SIZE
                    os.fsync(writer)
                finally:
                    os.close(writer)
                assert snapshot.read_bytes() == original
                xpf_opened(dylib, snapshot, original, snapshot_identity)
                assert active.read_bytes() == replacement
            else:
                raise AssertionError(case)
        finally:
            os.close(opened_before)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--historical-source", type=Path, required=True)
    parser.add_argument("--child-case", choices=("normal", "name-swap", "fd-snapshot"))
    args = parser.parse_args()
    if args.child_case:
        exercise_case(args.historical_source / "output/macos/libxpf.dylib", args.child_case)
        print(json.dumps({"case": args.child_case, "result": "passed"}))
        return
    check_shipped_binary()
    check_source(args.historical_source)
    for case in ("normal", "name-swap", "fd-snapshot"):
        completed = subprocess.run(
            [sys.executable, str(Path(__file__).resolve()), "--historical-source",
             str(args.historical_source), "--child-case", case],
            text=True, capture_output=True, timeout=20,
        )
        assert completed.returncode == 0, (
            f"{case}: exit={completed.returncode}\n{completed.stdout}\n{completed.stderr}"
        )
        receipt = next(line for line in completed.stdout.splitlines()
                       if line.startswith('{"case": '))
        assert json.loads(receipt)["result"] == "passed"
        print(f"PASS: historical XPF {case} opened the expected FD and closed it")
    print("LIMIT: the shipped iOS dylib was not executed; no offsets or device build validated")


if __name__ == "__main__":
    main()
