#!/usr/bin/env python3
"""Exercise OTA and Screen Time's actual RemoteCall cleanup helpers."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, signature: str) -> str:
    start = source.index(signature + " {")
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


root = Path(__file__).resolve().parents[1]
ota = (root / app_source_path("kexploit/ota.m")).read_text()
screen_time = (root / app_source_path("kexploit/screentime.m")).read_text()
ota_apply = function(ota, "static bool ota_apply_via_launchd_rc(bool disabled)")
st_patch = function(
    screen_time,
    "static bool st_patch_disabled_plist(bool killScreenTimeAgent,\n"
    "                                     bool killUsageTrackingAgent,\n"
    "                                     bool killHomed,\n"
    "                                     bool killFamilycircled,\n"
    "                                     bool disable)",
)


def assert_read_failure_cleanup(apply: str, reader: str, finish: str, buffer_size: str) -> None:
    """The new nil read path must unmap and finish before returning false."""
    read_call = f"NSMutableDictionary *plist = {reader}(proc, fileBuf);"
    branch = function(apply, "if (!plist)")
    mmap_failure = function(apply, "if (!proc.isHealthy || !fileBuf || (int64_t)fileBuf == -1)")
    unmap = f"RemoteArbCall(proc, munmap, fileBuf, {buffer_size});"
    cleanup = f"{finish}(proc);"
    assert apply.count(read_call) == 1
    assert apply.count(f"{finish}(proc)") == 3
    assert apply.count(cleanup) == 2
    assert mmap_failure.count(cleanup) == mmap_failure.count("return false;") == 1
    assert branch.count(unmap) == branch.count(cleanup) == 1
    assert branch.count("return false;") == 1
    assert branch.index(unmap) < branch.index(cleanup) < branch.index("return false;")
    assert apply.index(read_call) < apply.index(branch) < apply.index("int changed =")


assert_read_failure_cleanup(ota_apply, "ota_rc_read_plist", "ota_finish_remote_call", "kOTABufSize")
assert "ok = ota_finish_remote_call(proc) && ok;" in ota_apply
assert_read_failure_cleanup(
    st_patch, "st_rc_read_disabled_plist", "st_finish_remote_call", "kSTBufSize"
)
assert "return st_finish_remote_call(proc) && ok;" in st_patch

helpers = "\n".join((
    function(ota, "static bool ota_finish_remote_call(RemoteCall *proc)"),
    function(screen_time, "static bool st_finish_remote_call(RemoteCall *proc)"),
))
harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdio.h>

@interface RemoteCall : NSObject
@property(nonatomic) int cleanupResult;
@property(nonatomic) int cleanupCalls;
- (int)destroyRemoteCall;
@end
@implementation RemoteCall
- (int)destroyRemoteCall {
    self.cleanupCalls += 1;
    return self.cleanupResult;
}
@end
''' + helpers + r'''

int main(void) {
    @autoreleasepool {
        __weak RemoteCall *releasedOTA;
        @autoreleasepool {
            RemoteCall *good = [RemoteCall new];
            releasedOTA = good;
            assert(ota_finish_remote_call(good) && good.cleanupCalls == 1);
        }
        assert(releasedOTA == nil);

        __weak RemoteCall *retainedOTA;
        @autoreleasepool {
            RemoteCall *failed = [RemoteCall new];
            failed.cleanupResult = -1;
            retainedOTA = failed;
            assert(!ota_finish_remote_call(failed) && failed.cleanupCalls == 1);
        }
        assert(retainedOTA != nil && retainedOTA.cleanupCalls == 1);

        __weak RemoteCall *releasedST;
        @autoreleasepool {
            RemoteCall *good = [RemoteCall new];
            releasedST = good;
            assert(st_finish_remote_call(good) && good.cleanupCalls == 1);
        }
        assert(releasedST == nil);

        __weak RemoteCall *retainedST;
        @autoreleasepool {
            RemoteCall *failed = [RemoteCall new];
            failed.cleanupResult = -1;
            retainedST = failed;
            assert(!st_finish_remote_call(failed) && failed.cleanupCalls == 1);
        }
        assert(retainedST != nil && retainedST.cleanupCalls == 1);
    }
    puts("PASS: OTA and Screen Time retain failed RemoteCall sessions only");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-aux-remote-cleanup-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
