#!/usr/bin/env python3
"""Exercise the production RemoteCall cache-full ownership path."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()
methods = "\n".join(declaration(source, marker) for marker in (
    "- (struct vmshmem *)getShmemFromCache:",
    "- (struct vmshmem *)putShmemInCache:",
    "- (struct vmshmem *)get_shmemForPage:",
))
read = declaration(source, "- (BOOL)remoteRead:")
write = declaration(source, "- (BOOL)remote_write:(uint64_t)dst from:")
assert "@synchronized (self)" in read and "@synchronized (self)" in write
assert "[self get_shmemForPage:pageAddr]" in read and "[self get_shmemForPage:pageAddr]" in write
assert "mach_vm_deallocate(mach_task_self_, newShmem.localAddress, PAGE_SIZE)" in methods

fixture = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SHMEM_CACHE_SIZE 3
#undef PAGE_SIZE
#define PAGE_SIZE 16
#define KERN_SUCCESS 0
#define mach_task_self_ 1
typedef int kern_return_t;
struct vmshmem { uint64_t port, remoteAddress, localAddress; bool used; };
static int allocations, releases;
static bool fail_map;

static kern_return_t mach_vm_deallocate(int task, uint64_t address, uint64_t size) {
    (void)task; (void)size;
    assert(address);
    releases++;
    free((void *)(uintptr_t)address);
    return KERN_SUCCESS;
}
static struct vmshmem vmmapremotepage(uint64_t map, uint64_t address) {
    (void)map;
    if (fail_map) return (struct vmshmem){0};
    uint8_t *data = malloc(PAGE_SIZE);
    assert(data);
    memset(data, 0x55, PAGE_SIZE);
    allocations++;
    return (struct vmshmem){0, address, (uint64_t)(uintptr_t)data, true};
}

@interface Fixture : NSObject {
@public
    struct vmshmem _shmemCache[SHMEM_CACHE_SIZE];
    uint64_t _vmMap;
}
- (struct vmshmem *)getShmemFromCache:(uint64_t)address;
- (struct vmshmem *)putShmemInCache:(struct vmshmem *)mapping;
- (struct vmshmem *)get_shmemForPage:(uint64_t)address;
@end
@implementation Fixture
/* ACTUAL_METHODS */
@end
int main(void) {
    @autoreleasepool {
        Fixture *fixture = [Fixture new];
        for (uint64_t page = 1; page <= 3; page++) {
            struct vmshmem *value = [fixture get_shmemForPage:page * PAGE_SIZE];
            assert(value && value->used && value->localAddress);
        }
        assert(allocations == 3 && releases == 0);
        assert([fixture get_shmemForPage:PAGE_SIZE] == &fixture->_shmemCache[0]);
        assert(allocations == 3);
        for (uint64_t page = 4; page <= 12; page++) {
            assert([fixture get_shmemForPage:page * PAGE_SIZE] == NULL);
        }
        assert(allocations == 12 && releases == 9);
        fail_map = true;
        assert([fixture get_shmemForPage:13 * PAGE_SIZE] == NULL);
        assert(allocations == 12 && releases == 9);
        for (int i = 0; i < SHMEM_CACHE_SIZE; i++) {
            assert(fixture->_shmemCache[i].used);
            assert(mach_vm_deallocate(1, fixture->_shmemCache[i].localAddress, PAGE_SIZE) == 0);
        }
        assert(releases == allocations);
    }
    puts("PASS: full RemoteCall cache rejects pages without retaining their local mappings");
    return 0;
}
'''
fixture = fixture.replace("/* ACTUAL_METHODS */", methods)

with tempfile.TemporaryDirectory(prefix="eagle-rc-cache-full-") as directory:
    path = Path(directory) / "Fixture.m"
    binary = Path(directory) / "verify"
    path.write_text(fixture)
    subprocess.run([
        "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
        "-fsanitize=address,undefined", "-framework", "Foundation", str(path), "-o", str(binary),
    ], check=True, timeout=45)
    subprocess.run([str(binary)], check=True, timeout=20)
