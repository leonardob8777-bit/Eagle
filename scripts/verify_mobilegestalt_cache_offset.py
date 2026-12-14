#!/usr/bin/env python3
"""Exercise the production MobileGestalt offset parser with malformed sections."""

from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
native = (root / "EagleSources/kexploit/TaskRop/findcachedataoff.m").read_text()
ota = (root / "EagleSources/kexploit/ota.m").read_text()
screen = (root / "EagleSources/views/tweaks/mobilegestalt/GestaltView.swift").read_text()
assert "eagle_mobile_gestalt_cache_offset(" in native
assert "if (!header) goto done;" in native
assert "long offset = findcachedataoff(key);" in ota
assert "ota_find_mobilegestalt_cachedata_offset" not in ota
assert "guard cacheDataContains(offset, in: data) else { return nil }" in screen
assert "offset <= data.length - valueSize" in screen
assert "guard cacheDataContains(valueOffset, in: cacheData) else { return }" in screen
assert ".disabled(trollPadBinding == nil" in screen
assert ".disabled(internalStuffBinding == nil)" in screen

with tempfile.TemporaryDirectory(prefix="eagle-mg-offset-") as directory:
    binary = Path(directory) / "verify_mobilegestalt_cache_offset"
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-I", str(root / "EagleSources/kexploit/TaskRop"),
         str(root / "scripts/verify_mobilegestalt_cache_offset.c"),
         "-o", str(binary)],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
