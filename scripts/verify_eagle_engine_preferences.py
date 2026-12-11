#!/usr/bin/env python3
"""Verify engine preference storage with Foundation only and isolated defaults.

Only scalar persistence/identity helpers are extracted; no engine, patchfinder,
kernel access, kernelcache deletion or application-global defaults run.
"""
from pathlib import Path
import re
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

HELPER = app_source_path("EagleAdapters/Preferences/EagleEnginePreferences.m")


def verify_sources(root):
    sources = {}
    for filename in ("offsets.m", "utils.m"):
        path = app_source_path("kexploit/" + filename)
        actual = (root / path).read_text()
        assert '#import "../EagleAdapters/Preferences/EagleEnginePreferences.h"' in actual
        assert not re.search(r'@"lara\.', actual), "Legacy preference namespace returned: " + filename
        assert not re.search(
            r'\[(?:defaults|\[NSUserDefaults standardUserDefaults\]) '
            r'(?:objectForKey|stringForKey|setObject|removeObjectForKey):', actual
        ), "Direct engine preference access returned: " + filename
        sources[filename] = actual
    assert "EagleSetEnginePreference(defaults, kkerncacheidentitykey, identity)" in sources["offsets.m"]
    assert "EagleEnginePreferenceValue([NSUserDefaults standardUserDefaults], kkerncachekey)" in sources["offsets.m"]
    assert "EagleEnginePreferenceValue([NSUserDefaults standardUserDefaults], kkernprocoffset)" in sources["utils.m"]
    return sources


def scalar_helpers(sources):
    offsets = sources["offsets.m"]
    utils = sources["utils.m"]
    result = '''#import "EagleEnginePreferences.h"
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
NSUserDefaults *fixtureDefaults;
NSString *fixtureIdentity;
uint64_t t1sz_boot;
typedef struct { const char *name; uint32_t *value; } off32entry;
typedef struct { const char *name; uint64_t *value; } off64entry;
static NSString *const kkernprocoffset = @"kernprocoff";
static NSString *const kallprocoffset = @"allprocoff";
static NSString *runtimeidentity(void) { return fixtureIdentity; }
'''
    for marker in (
        "static bool identitymatches(", "static NSString *offkey(", "static bool loadoff32(",
        "static bool loadoff64(", "static bool loadt1szboot(", "static void saveoff32(", "static void saveoff64(",
    ):
        result += declaration(offsets, marker) + "\n\n"
    for marker in ("static uint64_t loadkernproc(", "static uint64_t loadallproc("):
        block = declaration(utils, marker)
        assert block.count("[NSUserDefaults standardUserDefaults]") == 1
        result += block.replace("[NSUserDefaults standardUserDefaults]", "fixtureDefaults", 1) + "\n\n"
    assert all(name not in result for name in ("ds_kread", "ds_kwrite", "xpf_", "removeItemAtPath", "sysctlbyname"))
    return result


def main():
    root = Path(__file__).resolve().parents[1]
    sources = verify_sources(root)
    fixture = (root / "scripts/verify_eagle_engine_preferences.m").read_text()
    assert fixture.count("/* SCALAR_HELPERS */") == 1
    with tempfile.TemporaryDirectory(prefix="eagle-engine-preferences-") as directory:
        work = Path(directory)
        source = work / "Fixture.m"
        source.write_text(fixture.replace("/* SCALAR_HELPERS */", scalar_helpers(sources)))
        binary = work / "verify"
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
            "-I", str((root / HELPER).parent), str(root / HELPER), str(source),
            "-framework", "Foundation", "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary), "observed"], check=True, timeout=30)
        suite = "test.eagle.engine.preferences." + uuid.uuid4().hex
        try:
            for phase in ("seed", "two-instances", "clear", "reopen"):
                subprocess.run([str(binary), phase, suite], check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", suite], check=True, timeout=30)
    print("PASS: native preference callsites, Foundation adapter, scalar helpers and fresh-process suite authority; no engine or app defaults")


if __name__ == "__main__":
    main()
