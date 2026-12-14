#!/usr/bin/env python3
"""Exercise Eagle's actual VM fallback reader with missing pages."""

from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
native = (ROOT / "EagleSources/kexploit/decrypt.m").read_text()
start = native.index("static int read_file_from_vm(")
end = native.index("\nstatic int decrypt_to_output(", start)
reader = native[start:end]
decrypt = native[end:native.index("\nint decrypt_binary_pid(", end)]
assert "uint8_t *decrypted = file_buf;" in decrypt
assert "malloc(file_size)" not in decrypt and "free(decrypted)" not in decrypt

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define PAGE_SIZE 16ULL
#define mach_task_self_ 0
struct vmshmem { bool used; uint64_t localAddress; };
static uint8_t first[16], third[16];
static struct vmshmem vmmapremotepage(uint64_t map, uint64_t address) {
    (void)map;
    if (address == 0x1000) return (struct vmshmem){true, (uint64_t)(uintptr_t)first};
    if (address == 0x1020) return (struct vmshmem){true, (uint64_t)(uintptr_t)third};
    return (struct vmshmem){false, 0};
}
static int mach_vm_deallocate(int task, uint64_t address, uint64_t size) {
    (void)task; (void)address; (void)size;
    return 0;
}
'''
fixture += reader
fixture += r'''
int main(void) {
    memset(first, 0x11, sizeof(first));
    memset(third, 0x33, sizeof(third));
    uint8_t *output = NULL;
    if (read_file_from_vm(0, 0x1000, 48, &output) != 0 || !output) return 1;
    for (int i = 0; i < 48; i++) {
        uint8_t expected = i < 16 ? 0x11 : (i < 32 ? 0 : 0x33);
        if (output[i] != expected) return 2;
    }
    free(output);
    if (read_file_from_vm(0, 0x1000, 0, &output) != -1) return 3;
    if (read_file_from_vm(0, 0x1000, 16, NULL) != -1) return 4;
    puts("PASS: VM fallback preserves mapped bytes and zeroes unmapped pages");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-decrypt-vm-") as directory:
    source = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run(["clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                    "-fsanitize=address,undefined", str(source), "-o", str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=15)
