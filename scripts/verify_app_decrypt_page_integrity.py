#!/usr/bin/env python3
"""Exercise Eagle's native encrypted-page copy and error paths."""

from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
native = (ROOT / "EagleSources/kexploit/decrypt.m").read_text()
start = native.index("static int decrypt_to_output(")
end = native.index("\nint decrypt_binary_pid(", start)
decrypt = native[start:end]

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#define PAGE_SIZE 16ULL
#define LC_ENCRYPTION_INFO 0x21
#define LC_ENCRYPTION_INFO_64 0x2c
#define mach_task_self_ 0
struct macho_ctx {
    uint32_t cryptid, cryptoff, cryptsize;
    uint64_t text_vmaddr, text_fileoff, text_filesize, binary_size, fat_offset, load_commands_end;
    bool is_64;
    uint32_t ncmds;
};
struct mach_header { uint32_t fields[7]; };
struct mach_header_64 { uint32_t fields[8]; };
struct load_command { uint32_t cmd, cmdsize; };
struct encryption_info_command {
    uint32_t cmd, cmdsize, cryptoff, cryptsize, cryptid;
};
struct encryption_info_command_64 {
    uint32_t cmd, cmdsize, cryptoff, cryptsize, cryptid, pad;
};
struct vmshmem { bool used; uint64_t localAddress; };
static bool allow_page;
static int writes;
static uint8_t remote_page[16], captured[64];
static uint64_t procbypid(pid_t pid) { (void)pid; return 1; }
static uint64_t taskbyproc(uint64_t proc) { (void)proc; return 1; }
static uint64_t task_get_vm_map(uint64_t task) { (void)task; return 1; }
static int find_text_segment_in_vm_map(uint64_t map, uint64_t off, uint64_t *addr) {
    (void)map; (void)off; *addr = 0x1000; return 0;
}
static struct vmshmem vmmapremotepage(uint64_t map, uint64_t addr) {
    (void)map;
    if (allow_page && addr == 0x1010)
        return (struct vmshmem){true, (uint64_t)(uintptr_t)remote_page};
    return (struct vmshmem){false, 0};
}
static int mach_vm_deallocate(int task, uint64_t addr, uint64_t size) {
    (void)task; (void)addr; (void)size; return 0;
}
static int write_file(const char *path, uint8_t *data, uint64_t size) {
    (void)path;
    writes++;
    if (size > sizeof(captured)) return 0;
    memcpy(captured, data, (size_t)size);
    return 0;
}
static void logmsg(const char *message) { (void)message; }
static void progupdate(double value) { (void)value; }
'''
fixture += decrypt
fixture += r'''
int main(void) {
    uint8_t binary[64] = {0};
    memset(remote_page, 0xab, sizeof(remote_page));
    struct encryption_info_command_64 command = {
        LC_ENCRYPTION_INFO_64, sizeof(command), 16, 16, 1, 0
    };
    memcpy(binary + sizeof(struct mach_header_64), &command, sizeof(command));
    struct macho_ctx ctx = {
        .cryptoff = 16, .cryptsize = 16, .is_64 = true, .ncmds = 1,
        .load_commands_end = sizeof(struct mach_header_64) + sizeof(struct encryption_info_command_64)
    };

    allow_page = false;
    if (decrypt_to_output("input", 1, binary, sizeof(binary), &ctx, "output") != -1 || writes)
        return 1;
    allow_page = true;
    if (decrypt_to_output("input", 1, binary, sizeof(binary), &ctx, "output") != 0 || writes != 1)
        return 2;
    for (int i = 16; i < 32; i++) if (captured[i] != 0xab) return 3;
    struct encryption_info_command_64 result;
    memcpy(&result, captured + sizeof(struct mach_header_64), sizeof(result));
    if (result.cryptid != 0) return 4;

    writes = 0;
    ctx.cryptsize = 0;
    if (decrypt_to_output("input", 1, binary, sizeof(binary), &ctx, "output") != -1 || writes)
        return 5;

    ctx.cryptoff = UINT32_MAX - 15;
    ctx.cryptsize = 32;
    ctx.ncmds = 0;
    allow_page = false;
    if (decrypt_to_output("input", 1, binary, (uint64_t)UINT32_MAX + 17,
                          &ctx, "output") != -1 || writes)
        return 6;
    puts("PASS: encrypted pages require complete reads and 64-bit range math");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-decrypt-pages-") as directory:
    source = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run(["clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                    "-Wno-unused-parameter", "-fsanitize=address,undefined",
                    str(source), "-o", str(binary)], check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=15)
