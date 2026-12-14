#!/usr/bin/env python3
"""Execute the production helper that releases clean RemoteCall cache pages."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()
helper = declaration(source, "static void rc_release_shmem_cache(")
destroy = declaration(source, "- (int)destroyRemoteCall {")
assert "@synchronized (self)" in destroy
assert "if (_destroyResult == 0 && _remoteCallDepth == 0) rc_release_shmem_cache(_shmemCache);" in destroy
assert destroy.index("rc_release_shmem_cache(_shmemCache)") < destroy.index("_destroyed = true;")
assert "@synchronized (self)" in declaration(source, "- (BOOL)remoteRead:")
assert "@synchronized (self)" in declaration(source, "- (BOOL)remote_write:(uint64_t)dst from:")

fixture = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SHMEM_CACHE_SIZE 3
#define PAGE_SIZE 16
#define KERN_SUCCESS 0
#define mach_task_self_ 1
typedef int kern_return_t;
struct vmshmem { uint64_t port, remoteAddress, localAddress; bool used; };
static uint64_t failAddress;
static int attempts, releases;
static kern_return_t mach_vm_deallocate(int task, uint64_t address, uint64_t size) {
    assert(task == mach_task_self_ && size == PAGE_SIZE && address);
    attempts++;
    if (address == failAddress) return 1;
    releases++;
    free((void *)(uintptr_t)address);
    return KERN_SUCCESS;
}
/* ACTUAL_HELPER */
static struct vmshmem mapped(uint64_t remoteAddress) {
    uint8_t *bytes = malloc(PAGE_SIZE);
    assert(bytes);
    memset(bytes, 0x55, PAGE_SIZE);
    return (struct vmshmem){0, remoteAddress, (uint64_t)(uintptr_t)bytes, true};
}
int main(void) {
    struct vmshmem clean[SHMEM_CACHE_SIZE] = {mapped(0x1000), mapped(0x2000)};
    rc_release_shmem_cache(clean);
    assert(attempts == 2 && releases == 2);
    for (int i = 0; i < SHMEM_CACHE_SIZE; i++)
        assert(!clean[i].used && !clean[i].localAddress);
    rc_release_shmem_cache(clean);
    assert(attempts == 2 && releases == 2);

    struct vmshmem failed[SHMEM_CACHE_SIZE] = {
        mapped(0x3000), mapped(0x4000), mapped(0x5000)
    };
    failAddress = failed[1].localAddress;
    rc_release_shmem_cache(failed);
    assert(attempts == 5 && releases == 4);
    assert(!failed[0].used && !failed[2].used);
    assert(failed[1].used && failed[1].localAddress == failAddress);
    assert(*(uint8_t *)(uintptr_t)failAddress == 0x55);
    failAddress = 0;
    rc_release_shmem_cache(failed);
    assert(attempts == 6 && releases == 5 && !failed[1].used);
    rc_release_shmem_cache(failed);
    assert(attempts == 6 && releases == 5);

    struct vmshmem empty[SHMEM_CACHE_SIZE] = {{.used = true}};
    rc_release_shmem_cache(empty);
    assert(!empty[0].used && !empty[0].localAddress && attempts == 6);
    puts("PASS: clean cache releases once; failed unmap retains its entry");
    return 0;
}
'''
fixture = fixture.replace("/* ACTUAL_HELPER */", helper)

with tempfile.TemporaryDirectory(prefix="eagle-rc-cache-teardown-") as directory:
    path = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    path.write_text(fixture)
    subprocess.run(["clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                    "-fsanitize=address,undefined", str(path), "-o", str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=15)
