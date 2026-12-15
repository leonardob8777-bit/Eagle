#!/usr/bin/env python3
"""Exercise the real OTA/Screen Time launchd plist writers with APFS fault stubs."""

from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, name: str) -> str:
    match = re.search(r"static bool " + name + r"\s*\([^)]*\)\s*\{", source)
    assert match, f"Missing native function {name}"
    cursor = match.end()
    depth = 1
    while depth:
        assert cursor < len(source), f"Unclosed native function {name}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[match.start():cursor]


root = Path(__file__).resolve().parents[1]
ota = (root / app_source_path("kexploit/ota.m")).read_text()
screen_time = (root / app_source_path("kexploit/screentime.m")).read_text()
writers = "\n".join((
    function(ota, "ota_rc_write_plist"),
    function(screen_time, "st_rc_write_disabled_plist"),
))

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/stat.h>

static const uint64_t kOTABufSize = 65536;
static const uint64_t kSTBufSize = 65536;
static const char *kOTAPlistAbsPath = "/fixture/ota/disabled.plist";
static const char *kSTPlistAbsPath = "/fixture/st/disabled.plist";
static bool ready = true;
static int ownerResult = 0;
static int modeResult = 0;
static int ownerCalls = 0;
static int modeCalls = 0;
static int writeCalls = 0;
static int openCalls = 0;
static bool copyFailure = false;
static bool writeFailure = false;
static bool pathFailure = false;

@interface RemoteCall : NSObject
@property(nonatomic) uint64_t trojanMem;
@property(nonatomic, getter=isHealthy) BOOL healthy;
- (BOOL)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)size;
- (BOOL)remote_write:(uint64_t)address string:(const char *)string;
@end
@implementation RemoteCall
- (BOOL)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)size {
    (void)address; (void)bytes; (void)size;
    return !copyFailure;
}
- (BOOL)remote_write:(uint64_t)address string:(const char *)string {
    (void)address; (void)string;
    return !pathFailure;
}
@end

static bool ds_is_ready(void) { return ready; }
static int apfs_own(const char *path, uid_t uid, gid_t gid) {
    (void)path; (void)uid; (void)gid;
    ownerCalls++;
    return ownerResult;
}
static int apfs_mod(const char *path, mode_t mode) {
    (void)path; (void)mode;
    modeCalls++;
    return modeResult;
}
static uint64_t fixture_open(uint64_t path, uint64_t flags, uint64_t mode) {
    (void)path; (void)flags; (void)mode;
    openCalls++;
    return 7;
}
static uint64_t fixture_write(uint64_t fd, uint64_t address, uint64_t length) {
    (void)fd; (void)address;
    writeCalls++;
    return writeFailure ? 0 : length;
}
static uint64_t fixture_close(uint64_t fd) { (void)fd; return 0; }
#define RemoteArbCall(proc, name, ...) fixture_##name(__VA_ARGS__)
''' + writers + r'''

static void reset(void) {
    ready = true;
    ownerResult = 0;
    modeResult = 0;
    ownerCalls = modeCalls = writeCalls = openCalls = 0;
    copyFailure = writeFailure = pathFailure = false;
}
static void exercise(RemoteCall *proc, NSDictionary *plist, const char *caseName,
                     bool expected, int expectedOwnerCalls, int expectedModeCalls) {
    bool ota = ota_rc_write_plist(proc, 0x2000, plist);
    bool st = st_rc_write_disabled_plist(proc, 0x2000, plist);
    if (ota != expected || st != expected ||
        ownerCalls != expectedOwnerCalls * 2 || modeCalls != expectedModeCalls * 2) {
        fprintf(stderr, "%s: OTA=%d ST=%d owner=%d mode=%d, expected %d/%d/%d\n",
                caseName, ota, st, ownerCalls, modeCalls,
                expected, expectedOwnerCalls * 2, expectedModeCalls * 2);
        abort();
    }
}
int main(void) {
    @autoreleasepool {
        RemoteCall *proc = [RemoteCall new];
        proc.trojanMem = 0x1000;
        proc.healthy = YES;
        NSDictionary *plist = @{ @"com.apple.example": @YES };

        reset();
        exercise(proc, plist, "successful metadata", true, 1, 1);
        reset();
        ownerResult = -1;
        exercise(proc, plist, "owner failure after write", false, 1, 0);
        reset();
        modeResult = -1;
        exercise(proc, plist, "mode failure after owner", false, 1, 1);
        reset();
        ready = false;
        exercise(proc, plist, "native APFS unavailable", true, 0, 0);
        reset();
        copyFailure = true;
        exercise(proc, plist, "remote buffer failure", false, 0, 0);
        reset();
        writeFailure = true;
        exercise(proc, plist, "remote write failure", false, 0, 0);
        reset();
        pathFailure = true;
        exercise(proc, plist, "remote path copy failure", false, 0, 0);
        assert(openCalls == 0 && writeCalls == 0);
        reset();
        proc.trojanMem = 0;
        exercise(proc, plist, "remote path address missing", false, 0, 0);
        assert(openCalls == 0 && writeCalls == 0);
    }
    puts("PASS: OTA and Screen Time report APFS metadata failure after plist write");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-system-plist-metadata-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
