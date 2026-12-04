#!/usr/bin/env python3
"""Exercise native persistence cleanup without kernel or device access."""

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


def main():
    root = Path(__file__).resolve().parents[1]
    source = (root / app_source_path("kexploit/persistence.m")).read_text()
    finish = function(source, "static bool persist_finish_remote_call(RemoteCall *proc)")
    copy_token = function(source, "static bool persist_copy_remote_token(RemoteCall *proc, uint64_t destination,\n                                      uint64_t source, int timeout)")
    standard = function(source, "bool transfer_krw_to_launchd(void)")
    ios16 = function(source, "static bool transfer_krw_to_launchd_ios16(void)")
    for implementation in (standard, ios16):
        assert "assert(tokenRemote)" not in implementation
        assert 'NSLog(@"Primitive:' not in implementation
        assert implementation.count("persist_finish_remote_call(proc)") == 1
        assert implementation.index("persist_finish_remote_call(proc)") < implementation.index(
            'setObject:primitive forKey:@"KRWPrimitive"'
        ), "Primitive was published before native cleanup"
    assert "strcpy" not in standard and "strcpy" not in ios16
    assert standard.count("persist_copy_remote_token(proc,") == 4
    assert "controlFilePortResult != 0 || rwFilePortResult != 0" in standard
    assert "controlFilePortResult != 0 || rwFilePortResult != 0" in ios16
    assert source.count("persist_copy_remote_token(proc, mem + 0x200") == 2

    harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#undef PAGE_SIZE
#define PAGE_SIZE 16384
#define RemoteArbCallWithTimeout(timeout, instance, function, destination, source, capacity) \
    ((void)(timeout), (void)(instance), function((char *)(uintptr_t)(destination), \
                                           (const char *)(uintptr_t)(source), capacity))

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
''' + finish + copy_token + r'''
int main(void) {
    @autoreleasepool {
        RemoteCall *good = [RemoteCall new];
        assert(persist_finish_remote_call(good));
        assert(good.cleanupCalls == 1);

        RemoteCall *failed = [RemoteCall new];
        failed.cleanupResult = -1;
        __weak RemoteCall *retained = failed;
        assert(!persist_finish_remote_call(failed));
        assert(failed.cleanupCalls == 1);
        failed = nil;
        assert(retained != nil && retained.cleanupCalls == 1);

        RemoteCall *copy = [RemoteCall new];
        void *storage = NULL;
        assert(posix_memalign(&storage, PAGE_SIZE, PAGE_SIZE * 2) == 0);
        memset(storage, 0xCD, PAGE_SIZE * 2);
        char *destination = (char *)storage + 0x200;
        char *source = malloc(PAGE_SIZE * 2);
        assert(source != NULL);
        uint64_t destinationAddress = (uint64_t)(uintptr_t)destination;
        uint64_t sourceAddress = (uint64_t)(uintptr_t)source;
        assert(!persist_copy_remote_token(copy, 0x4200, 0, 5000));
        strcpy(source, "valid-token");
        assert(persist_copy_remote_token(copy, destinationAddress, sourceAddress, 5000));
        assert(strcmp(destination, "valid-token") == 0);
        source[0] = '\0';
        assert(!persist_copy_remote_token(copy, destinationAddress, sourceAddress, 5000));
        memset(source, 'x', PAGE_SIZE * 2 - 1);
        source[PAGE_SIZE * 2 - 1] = '\0';
        assert(!persist_copy_remote_token(copy, destinationAddress, sourceAddress, 5000));
        assert(destination[PAGE_SIZE - 0x200 - 1] == '\0');
        assert(((unsigned char *)storage)[PAGE_SIZE] == 0xCD);
        free(source);
        free(storage);
    }
    puts("PASS: native cleanup retains failed sessions and token copies enforce page bounds");
    return 0;
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-persistence-cleanup-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.m"
        fixture.write_text(harness)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
            "-framework", "Foundation", str(fixture), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
