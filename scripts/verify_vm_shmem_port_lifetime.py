#!/usr/bin/env python3
"""Exercise the actual VM mapping helper's named-entry ownership paths."""

from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
native = (ROOT / "EagleSources/kexploit/TaskRop/vm.m").read_text()
mapping = native[native.index("struct vmshmem vmcreateshmemwithobj("):
                 native.index("\nstruct vmshmem vmmapremotepage(")]

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint64_t mach_vm_address_t;
typedef uint64_t memory_object_size_t;
typedef uint64_t memory_object_offset_t;
typedef uint32_t mach_port_t;
typedef int kern_return_t;
typedef int vm_prot_t;
#define MACH_PORT_NULL 0
#define KERN_SUCCESS 0
#define PAGE_SIZE 4096
#define VM_FLAGS_ANYWHERE 1
#define VM_PROT_READ 1
#define VM_PROT_WRITE 2
#define VM_PROT_ALL 7
#define VM_PROT_IS_MASK 8
#define VM_INHERIT_NONE 0
#define FALSE 0
#define mach_task_self_ 1
#define VM_MIN_KERNEL_ADDRESS 0
#define VM_PAGE_PACKED_PTR_BITS 38
#define VM_PAGE_PACKED_PTR_SHIFT 0
#define off_vm_object_vo_un1_vou_size 0
#define off_vm_named_entry_backing_copy 0
#define off_vm_named_entry_size 0
#define off_vm_object_ref_count 0
#define mach_vm_round_page(v) (((v) + PAGE_SIZE - 1) & ~(PAGE_SIZE - 1))
#define VM_PACKING_IS_BASE_RELATIVE(p) 0

struct vmobj { uint64_t vmAddress, address, objectOffset, entryOffset; };
struct vmshmem { uint64_t port, remoteAddress, localAddress; bool used; };
struct vmmapentry {
    uint32_t vme_kernel_object, is_sub_map, vme_object_or_delta;
    uint64_t vme_offset;
};
struct vmpackingparams {
    uint64_t vmpp_base;
    uint8_t vmpp_bits, vmpp_shift, vmpp_base_relative;
};

static int mode, alloc_count, map_count, release_count, dealloc_count;
static mach_port_t released_port;
static void reset(int selected) {
    mode = selected;
    alloc_count = map_count = release_count = dealloc_count = 0;
    released_port = 0;
}
static const char *mach_error_string(int code) { (void)code; return "fixture"; }
static uint64_t ds_kread64(uint64_t addr) { (void)addr; return PAGE_SIZE; }
static uint32_t ds_kread32(uint64_t addr) { (void)addr; return 1; }
static void ds_kreadbuf(uint64_t addr, void *out, size_t size) {
    (void)addr;
    memset(out, 0, size);
    if (mode == 3) ((struct vmmapentry *)out)->is_sub_map = 1;
}
static void ds_kwrite32(uint64_t addr, uint32_t value) { (void)addr; (void)value; }
static void ds_kwritezoneelement(uint64_t addr, void *value, size_t size) {
    (void)addr; (void)value; (void)size;
}
static uint64_t task_get_ipc_port_kobject(uint32_t task, uint32_t port) {
    (void)task; (void)port; return 0x5000;
}
static uint32_t task_self(void) { return 1; }
static uint64_t vmpackptr(uint64_t ptr, struct vmpackingparams *params) {
    (void)ptr; (void)params; return 1;
}
static kern_return_t mach_vm_allocate(uint32_t task, mach_vm_address_t *address,
                                      uint64_t size, int flags) {
    (void)task; (void)size; (void)flags;
    alloc_count++;
    if (mode == 1) return 1;
    *address = 0x100000;
    return KERN_SUCCESS;
}
static kern_return_t mach_make_memory_entry_64(
    uint32_t task, memory_object_size_t *size, memory_object_offset_t offset,
    int protection, mach_port_t *port, mach_port_t parent) {
    (void)task; (void)size; (void)offset; (void)protection; (void)parent;
    *port = 123;
    return mode == 2 ? 1 : KERN_SUCCESS;
}
static kern_return_t mach_vm_map(
    uint32_t task, mach_vm_address_t *address, uint64_t size, uint64_t mask,
    int flags, mach_port_t port, memory_object_offset_t offset, int copy,
    vm_prot_t current, vm_prot_t maximum, int inheritance) {
    (void)task; (void)size; (void)mask; (void)flags; (void)port;
    (void)offset; (void)copy; (void)current; (void)maximum; (void)inheritance;
    map_count++;
    if (mode == 4) return 1;
    *address = 0x200000;
    return KERN_SUCCESS;
}
static kern_return_t mach_port_deallocate(uint32_t task, mach_port_t port) {
    (void)task;
    release_count++;
    released_port = port;
    return KERN_SUCCESS;
}
static kern_return_t mach_vm_deallocate(uint32_t task, mach_vm_address_t address,
                                        uint64_t size) {
    (void)task; (void)address; (void)size;
    dealloc_count++;
    return KERN_SUCCESS;
}

/* ACTUAL_MAPPING */

static int check(int selected, int map_expected, bool used_expected) {
    reset(selected);
    struct vmobj object = { 0x900000, 0x800000, 0, 0 };
    struct vmshmem result = vmcreateshmemwithobj(&object);
    if (map_count != map_expected || result.used != used_expected) return 1;
    if (selected == 1)
        return alloc_count == 1 && release_count == 0 && dealloc_count == 0 ? 0 : 2;
    if (release_count != 1 || released_port != 123 || dealloc_count != 1) return 3;
    if (result.port != MACH_PORT_NULL) return 4;
    if (used_expected && result.localAddress != 0x200000) return 5;
    if (!used_expected && result.localAddress != 0) return 6;
    return 0;
}
int main(void) {
    if (check(0, 1, true)) return 1;
    if (check(1, 0, false)) return 2;
    if (check(2, 0, false)) return 3;
    if (check(3, 0, false)) return 4;
    if (check(4, 1, false)) return 5;
    puts("PASS: actual VM helper releases named-entry right on all mapped and failed paths");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-vm-shmem-") as directory:
    root = Path(directory)
    source = root / "verify.c"
    binary = root / "verify"
    source.write_text(fixture.replace("/* ACTUAL_MAPPING */", mapping))
    subprocess.run([
        "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
        "-fsanitize=address,undefined", str(source), "-o", str(binary),
    ], check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)

    if sys.platform == "darwin":
        host_source = ROOT / "scripts/fixtures/verify_mach_entry_lifetime.c"
        host_binary = root / "verify-host"
        subprocess.run([
            "clang", "-Wall", "-Wextra", "-Werror", str(host_source),
            "-o", str(host_binary),
        ], check=True, timeout=30)
        subprocess.run([str(host_binary)], check=True, timeout=10)
