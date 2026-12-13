#!/usr/bin/env python3
"""Exercise the public OTA/Screen Time entry points with a fake native lease."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, signature: str) -> str:
    marker = signature + " {"
    assert source.count(marker) == 1, f"Expected one function: {signature}"
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), f"Unclosed function: {signature}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


root = Path(__file__).resolve().parents[1]
ota = (root / app_source_path("kexploit/ota.m")).read_text()
screen_time = (root / app_source_path("kexploit/screentime.m")).read_text()
entry_points = "\n".join((
    function(ota, "bool ota_set_disabled(bool disabled)"),
    function(
        screen_time,
        "bool screentime_disable(bool killScreenTimeAgent,\n"
        "                        bool killUsageTrackingAgent,\n"
        "                        bool killHomed,\n"
        "                        bool killFamilycircled)",
    ),
    function(screen_time, "bool screentime_enable(void)"),
))

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static bool allowLease = false;
static bool throwDuringWork = false;
static bool operationResult = true;
static int begins = 0;
static int ends = 0;
static int mutations = 0;
static int remoteCalls = 0;
static const char *kSTBackupPath = "/fixture/backup";
static const char *kSTPrefsPath = "/fixture/prefs";

bool eagle_rc_lease_begin_operation(void) {
    begins++;
    return allowLease;
}
void eagle_rc_lease_end_operation(void) {
    ends++;
}
static bool ota_apply_via_launchd_rc(bool disabled) {
    (void)disabled;
    mutations++;
    remoteCalls++;
    if (throwDuringWork) @throw [NSException exceptionWithName:@"fixture" reason:nil userInfo:nil];
    return operationResult;
}
static void st_backup_prefs(void) { mutations++; }
static void st_remove_prefs(void) { mutations++; }
static void st_killproc(const char *name) { (void)name; mutations++; }
static bool st_patch_disabled_plist(bool agent, bool usage, bool homed, bool family, bool disabled) {
    (void)agent; (void)usage; (void)homed; (void)family; (void)disabled;
    mutations++;
    remoteCalls++;
    if (throwDuringWork) @throw [NSException exceptionWithName:@"fixture" reason:nil userInfo:nil];
    return operationResult;
}
static int fixture_access(const char *path, int mode) { (void)path; (void)mode; return -1; }
static bool ds_is_ready(void) { return false; }
static bool apfs_own(const char *path, int uid, int gid) {
    (void)path; (void)uid; (void)gid; mutations++; return true;
}
static bool apfs_mod(const char *path, int mode) {
    (void)path; (void)mode; mutations++; return true;
}
#define access fixture_access
''' + entry_points + r'''

static void expect_unchanged(int previousMutations, int previousRemoteCalls) {
    assert(mutations == previousMutations && remoteCalls == previousRemoteCalls);
}

int main(void) {
    @autoreleasepool {
        assert(!ota_set_disabled(true));
        assert(!screentime_disable(true, true, true, true));
        assert(!screentime_enable());
        assert(begins == 3 && ends == 0);
        expect_unchanged(0, 0);

        allowLease = true;
        assert(ota_set_disabled(true));
        assert(ends == 1 && remoteCalls == 1);
        assert(screentime_disable(true, true, false, false));
        assert(ends == 2 && remoteCalls == 2);
        assert(screentime_enable());
        assert(ends == 3 && remoteCalls == 3);

        operationResult = false;
        assert(!ota_set_disabled(false));
        assert(!screentime_disable(false, false, false, false));
        assert(!screentime_enable());
        assert(ends == 6 && begins == 9);

        throwDuringWork = true;
        @try { ota_set_disabled(true); assert(false); }
        @catch (NSException *exception) { assert([exception.name isEqualToString:@"fixture"]); }
        @try { screentime_disable(true, true, false, false); assert(false); }
        @catch (NSException *exception) { assert([exception.name isEqualToString:@"fixture"]); }
        @try { screentime_enable(); assert(false); }
        @catch (NSException *exception) { assert([exception.name isEqualToString:@"fixture"]); }
        assert(ends == 9 && begins == 12);
    }
    puts("PASS: OTA and Screen Time reject busy native leases before mutation and balance release");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-aux-native-lease-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
