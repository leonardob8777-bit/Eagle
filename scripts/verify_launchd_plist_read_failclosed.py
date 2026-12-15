#!/usr/bin/env python3
"""Fault-inject the real OTA/Screen Time launchd plist readers and callers."""

from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, name: str) -> str:
    match = re.search(r"static (?:bool|NSMutableDictionary \*)\s*" + name + r"\s*\([^)]*\)\s*\{", source)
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
native = "\n".join((
    function(ota, "ota_rc_read_plist"),
    function(ota, "ota_apply_via_launchd_rc"),
    function(screen_time, "st_rc_read_disabled_plist"),
    function(screen_time, "st_patch_disabled_plist"),
))

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

static const uint64_t kOTABufSize = 65536;
static const uint64_t kSTBufSize = 65536;
static const char *kOTAPlistAbsPath = "/fixture/ota/disabled.plist";
static const char *kSTPlistAbsPath = "/fixture/st/disabled.plist";
static const char *kST_ScreenTimeAgent = "com.apple.ScreenTimeAgent";
static const char *kST_UsageTrackingAgent = "com.apple.UsageTrackingAgent";
static const char *kST_Homed = "com.apple.homed";
static const char *kST_Familycircled = "com.apple.familycircled";
static bool mapFailure, openFailure, pathFailure, readFailure, closeFailure, remoteReadFailure;
static bool forceEmpty, mallocFailure;
static bool unhealthyOnMmap, unhealthyOnOpen, unhealthyOnEOF, unhealthyOnClose, unhealthyOnRemoteRead;
static bool zeroFd;
static NSData *fileData;
static NSUInteger readPosition;
static uint64_t maxReadChunk;
static int writes, finishes, unmaps, readCalls, closeCalls;

@interface RemoteCall : NSObject
@property(nonatomic) uint64_t trojanMem;
@property(nonatomic, getter=isHealthy) BOOL healthy;
- (BOOL)remote_write:(uint64_t)address string:(const char *)string;
- (BOOL)remoteRead:(uint64_t)address to:(void *)bytes size:(uint64_t)size;
@end
@implementation RemoteCall
- (BOOL)remote_write:(uint64_t)address string:(const char *)string {
    (void)address; (void)string;
    return !pathFailure;
}
- (BOOL)remoteRead:(uint64_t)address to:(void *)bytes size:(uint64_t)size {
    (void)address;
    if (remoteReadFailure || size > fileData.length) return NO;
    memcpy(bytes, fileData.bytes, (size_t)size);
    if (unhealthyOnRemoteRead) self.healthy = NO;
    return YES;
}
@end

static RemoteCall *fixtureProc;
static RemoteCall *ota_create_launchd_rc(void) { return fixtureProc; }
static RemoteCall *st_create_launchd_rc(void) { return fixtureProc; }
static bool ota_finish_remote_call(RemoteCall *proc) { (void)proc; finishes++; return true; }
static bool st_finish_remote_call(RemoteCall *proc) { (void)proc; finishes++; return true; }
static NSArray<NSString *> *ota_daemon_labels(void) {
    return @[@"com.apple.mobile.softwareupdated"];
}
static bool ota_run_enable_cleanup(void) { return true; }
static bool ota_rc_write_plist(RemoteCall *proc, uint64_t fileBuf, NSDictionary *plist) {
    (void)proc; (void)fileBuf;
    if (![plist[@"other.label"] isEqual:@YES]) {
        fprintf(stderr, "OTA writer lost unrelated launchd key\n");
        abort();
    }
    writes++;
    return true;
}
static bool st_rc_write_disabled_plist(RemoteCall *proc, uint64_t fileBuf, NSDictionary *plist) {
    (void)proc; (void)fileBuf;
    if (![plist[@"other.label"] isEqual:@YES]) {
        fprintf(stderr, "Screen Time writer lost unrelated launchd key\n");
        abort();
    }
    writes++;
    return true;
}

static uint64_t fixture_mmap(uint64_t addr, uint64_t size, uint64_t prot,
                             uint64_t flags, uint64_t fd, uint64_t offset) {
    (void)addr; (void)size; (void)prot; (void)flags; (void)fd; (void)offset;
    if (unhealthyOnMmap) fixtureProc.healthy = NO;
    return mapFailure ? UINT64_MAX : 0x2000;
}
static uint64_t fixture_munmap(uint64_t addr, uint64_t size) {
    (void)addr; (void)size;
    unmaps++;
    return 0;
}
static uint64_t fixture_open(uint64_t path, uint64_t flags, uint64_t mode) {
    (void)path; (void)mode;
    assert((flags & (O_NONBLOCK | O_CLOEXEC)) == (O_NONBLOCK | O_CLOEXEC));
    if (unhealthyOnOpen) fixtureProc.healthy = NO;
    return openFailure ? UINT64_MAX : (zeroFd ? 0 : 7);
}
static uint64_t fixture_read(uint64_t fd, uint64_t buf, uint64_t size) {
    (void)fd; (void)buf;
    readCalls++;
    if (readFailure) return UINT64_MAX;
    if (forceEmpty) return 0;
    NSUInteger remaining = fileData.length - readPosition;
    if (remaining == 0 && unhealthyOnEOF) fixtureProc.healthy = NO;
    uint64_t count = remaining < size ? remaining : size;
    if (maxReadChunk && count > maxReadChunk) count = maxReadChunk;
    readPosition += (NSUInteger)count;
    return count;
}
static uint64_t fixture_close(uint64_t fd) {
    (void)fd;
    closeCalls++;
    if (unhealthyOnClose) fixtureProc.healthy = NO;
    return closeFailure ? UINT64_MAX : 0;
}
static void *fixture_malloc(size_t size) {
    return mallocFailure ? NULL : malloc(size);
}
#define RemoteArbCall(proc, name, ...) fixture_##name(__VA_ARGS__)
#define malloc fixture_malloc
''' + native + r'''
#undef malloc

static void reset(NSData *data) {
    mapFailure = openFailure = pathFailure = readFailure = closeFailure = remoteReadFailure = false;
    forceEmpty = mallocFailure = false;
    unhealthyOnMmap = unhealthyOnOpen = unhealthyOnEOF = unhealthyOnClose = false;
    unhealthyOnRemoteRead = zeroFd = false;
    fileData = data;
    readPosition = 0;
    maxReadChunk = 0;
    writes = finishes = unmaps = readCalls = closeCalls = 0;
    fixtureProc.trojanMem = 0x1000;
    fixtureProc.healthy = YES;
}
static void check(const char *name, bool expected, int expectedWrites, int expectedUnmaps) {
    readPosition = 0;
    bool ota = ota_apply_via_launchd_rc(true);
    readPosition = 0;
    fixtureProc.healthy = YES;
    bool st = st_patch_disabled_plist(true, false, false, false, true);
    int expectedCloses = (mapFailure || unhealthyOnMmap || fixtureProc.trojanMem == 0 ||
                          pathFailure || openFailure || unhealthyOnOpen) ? 0 : 2;
    if (ota != expected || st != expected || writes != expectedWrites * 2 ||
        finishes != 2 || unmaps != expectedUnmaps * 2 || closeCalls != expectedCloses) {
        fprintf(stderr, "%s: OTA=%d ST=%d writes=%d finish=%d unmap=%d close=%d\n",
                name, ota, st, writes, finishes, unmaps, closeCalls);
        abort();
    }
}
int main(void) {
    @autoreleasepool {
        fixtureProc = [RemoteCall new];
        NSData *good = [NSPropertyListSerialization dataWithPropertyList:
                        @{ @"other.label": @YES }
                        format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        reset(good);
        check("valid read retains other labels", true, 1, 1);
        reset(good); maxReadChunk = 7;
        check("short reads accumulate to EOF", true, 1, 1);
        reset(good); zeroFd = true;
        check("healthy fd zero is valid", true, 1, 1);
        reset(good); maxReadChunk = 1;
        check("bounded remote read calls", false, 0, 1);
        reset(good); mapFailure = true;
        check("remote mmap MAP_FAILED", false, 0, 0);
        reset(good); unhealthyOnMmap = true;
        check("remote mmap unhealthy", false, 0, 0);
        reset(good); fixtureProc.trojanMem = 0;
        check("scratch unavailable", false, 0, 1);
        reset(good); pathFailure = true;
        check("path copy failed", false, 0, 1);
        reset(good); openFailure = true;
        check("remote open failed", false, 0, 1);
        reset(good); unhealthyOnOpen = true; zeroFd = true;
        check("remote open zero while unhealthy", false, 0, 1);
        reset(good); readFailure = true;
        check("remote read failed", false, 0, 1);
        reset(good); unhealthyOnEOF = true;
        check("remote EOF zero while unhealthy", false, 0, 1);
        reset(good); closeFailure = true;
        check("remote close failed", false, 0, 1);
        reset(good); unhealthyOnClose = true;
        check("remote close zero while unhealthy", false, 0, 1);
        reset(good); forceEmpty = true;
        check("empty plist", false, 0, 1);
        reset([NSMutableData dataWithLength:kOTABufSize]);
        check("exactly full buffer rejected", false, 0, 1);
        reset([NSMutableData dataWithLength:kOTABufSize + 1]);
        check("file larger than buffer rejected", false, 0, 1);
        reset(good); mallocFailure = true;
        check("local allocation failed", false, 0, 1);
        reset(good); remoteReadFailure = true;
        check("remote buffer copy failed", false, 0, 1);
        reset(good); unhealthyOnRemoteRead = true;
        check("remote buffer copy unhealthy", false, 0, 1);
        reset([@"malformed" dataUsingEncoding:NSUTF8StringEncoding]);
        check("plist parse failed", false, 0, 1);
    }
    puts("PASS: uncertain launchd reads cannot rewrite disabled.plist");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-launchd-read-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
