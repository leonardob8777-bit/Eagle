#!/usr/bin/env python3
"""Run Eagle's parser and decrypt writer on structurally valid thin/FAT images."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/kexploit/decrypt.m"
native = SOURCE.read_text()
parser = native[native.index("static int parse_macho("):native.index("\nint is_encrypted_path(")]
decrypt = native[native.index("static int decrypt_to_output("):native.index("\nint decrypt_binary_pid(")]

fixture = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <mach-o/loader.h>
#include <mach-o/fat.h>
#include <libkern/OSByteOrder.h>

#ifdef PAGE_SIZE
#undef PAGE_SIZE
#endif
#define PAGE_SIZE UINT64_C(0x4000)
#define THIN_SIZE (PAGE_SIZE * 3)
#define FAT_SLICE_OFFSET PAGE_SIZE
#define FAT_SIZE (FAT_SLICE_OFFSET + THIN_SIZE)
#define IMAGE_BASE UINT64_C(0x100000000)
#define mach_task_self_ 0

struct macho_ctx {
    uint32_t cryptid, cryptoff, cryptsize;
    uint64_t text_vmaddr, text_fileoff, text_filesize, binary_size, fat_offset, load_commands_end;
    bool is_64;
    uint32_t ncmds;
};
struct vmshmem { bool used; uint64_t localAddress; };

static uint8_t decryptedPages[2][PAGE_SIZE];
static uint8_t published[FAT_SIZE];
static uint64_t publishedSize, expectedTextFileoff;
static unsigned availablePages, pageMaps, deallocations, publications;

static uint64_t procbypid(pid_t pid) { assert(pid == 42); return 0x100; }
static uint64_t taskbyproc(uint64_t proc) { assert(proc == 0x100); return 0x200; }
static uint64_t task_get_vm_map(uint64_t task) { assert(task == 0x200); return 0x300; }
static int find_text_segment_in_vm_map(uint64_t vmMap, uint64_t fileoff,
                                       uint64_t *address) {
    assert(vmMap == 0x300 && fileoff == expectedTextFileoff && address);
    *address = IMAGE_BASE;
    return 0;
}
static struct vmshmem vmmapremotepage(uint64_t vmMap, uint64_t address) {
    assert(vmMap == 0x300);
    pageMaps++;
    if (address == IMAGE_BASE + PAGE_SIZE && availablePages >= 1) {
        return (struct vmshmem){true, (uint64_t)(uintptr_t)decryptedPages[0]};
    }
    if (address == IMAGE_BASE + PAGE_SIZE * 2 && availablePages >= 2) {
        return (struct vmshmem){true, (uint64_t)(uintptr_t)decryptedPages[1]};
    }
    return (struct vmshmem){false, 0};
}
static int mach_vm_deallocate(int task, uint64_t address, uint64_t size) {
    assert(task == 0 && size == PAGE_SIZE);
    assert(address == (uint64_t)(uintptr_t)decryptedPages[0] ||
           address == (uint64_t)(uintptr_t)decryptedPages[1]);
    deallocations++;
    return 0;
}
static int write_file(const char *path, uint8_t *data, uint64_t size) {
    assert(strcmp(path, "output") == 0 && data && size <= sizeof(published));
    publications++;
    publishedSize = size;
    memcpy(published, data, (size_t)size);
    return 0;
}
static void logmsg(const char *message) { (void)message; }
static void progupdate(double value) { assert(value >= 0.0 && value <= 1.0); }

/* ACTUAL_PARSER */
/* ACTUAL_DECRYPT */

static void make_thin(uint8_t *buffer) {
    memset(buffer, 0, THIN_SIZE);
    struct mach_header_64 header = {0};
    header.magic = MH_MAGIC_64;
    header.cputype = CPU_TYPE_ARM64;
    header.cpusubtype = CPU_SUBTYPE_ARM64_ALL;
    header.filetype = MH_EXECUTE;
    header.ncmds = 2;
    header.sizeofcmds = sizeof(struct segment_command_64) +
                        sizeof(struct encryption_info_command_64);

    struct segment_command_64 text = {0};
    text.cmd = LC_SEGMENT_64;
    text.cmdsize = sizeof(text);
    memcpy(text.segname, "__TEXT", 6);
    text.vmaddr = IMAGE_BASE;
    text.vmsize = THIN_SIZE;
    text.fileoff = 0;
    text.filesize = THIN_SIZE;
    text.maxprot = VM_PROT_READ | VM_PROT_EXECUTE;
    text.initprot = text.maxprot;

    struct encryption_info_command_64 encryption = {0};
    encryption.cmd = LC_ENCRYPTION_INFO_64;
    encryption.cmdsize = sizeof(encryption);
    encryption.cryptoff = PAGE_SIZE;
    encryption.cryptsize = PAGE_SIZE * 2;
    encryption.cryptid = 1;

    memcpy(buffer, &header, sizeof(header));
    memcpy(buffer + sizeof(header), &text, sizeof(text));
    memcpy(buffer + sizeof(header) + sizeof(text), &encryption, sizeof(encryption));
    assert(sizeof(header) + header.sizeofcmds < PAGE_SIZE);
    buffer[0x300] = 0x5a; // Distinct clear-text data after load commands.
    memset(buffer + PAGE_SIZE, 0xee, PAGE_SIZE * 2);
}

static void make_fat(uint8_t *buffer) {
    memset(buffer, 0, FAT_SIZE);
    struct fat_header header = {FAT_MAGIC, OSSwapHostToBigInt32(1)};
    struct fat_arch arm = {
        OSSwapHostToBigInt32(CPU_TYPE_ARM64),
        OSSwapHostToBigInt32(CPU_SUBTYPE_ARM64_ALL),
        OSSwapHostToBigInt32((uint32_t)FAT_SLICE_OFFSET),
        OSSwapHostToBigInt32((uint32_t)THIN_SIZE),
        OSSwapHostToBigInt32(14),
    };
    memcpy(buffer, &header, sizeof(header));
    memcpy(buffer + sizeof(header), &arm, sizeof(arm));
    make_thin(buffer + FAT_SLICE_OFFSET);
    buffer[0x300] = 0x6b; // Distinct FAT prefix; must remain untouched.
}

static void set_expected_output(uint8_t *expected, const uint8_t *original,
                                uint64_t size, uint64_t sliceOffset) {
    memcpy(expected, original, (size_t)size);
    memcpy(expected + sliceOffset + PAGE_SIZE, decryptedPages[0], PAGE_SIZE);
    memcpy(expected + sliceOffset + PAGE_SIZE * 2, decryptedPages[1], PAGE_SIZE);
    uint64_t encryptionOffset = sliceOffset + sizeof(struct mach_header_64) +
                                sizeof(struct segment_command_64);
    struct encryption_info_command_64 command = {0};
    memcpy(&command, expected + encryptionOffset, sizeof(command));
    assert(command.cmd == LC_ENCRYPTION_INFO_64 && command.cryptid == 1);
    command.cryptid = 0;
    memcpy(expected + encryptionOffset, &command, sizeof(command));
}

static void verify_one(bool fat) {
    uint64_t size = fat ? FAT_SIZE : THIN_SIZE;
    uint64_t sliceOffset = fat ? FAT_SLICE_OFFSET : 0;
    uint8_t *original = malloc((size_t)size);
    uint8_t *working = malloc((size_t)size);
    uint8_t *expected = malloc((size_t)size);
    assert(original && working && expected);
    if (fat) make_fat(original); else make_thin(original);

    struct macho_ctx context;
    assert(parse_macho(original, size, &context) == 0);
    assert(context.cryptid == 1 && context.cryptoff == sliceOffset + PAGE_SIZE);
    assert(context.cryptsize == PAGE_SIZE * 2 && context.text_fileoff == sliceOffset);
    assert(context.text_filesize == THIN_SIZE && context.fat_offset == sliceOffset);
    assert(context.binary_size == size && context.is_64);
    assert(context.load_commands_end == sliceOffset + sizeof(struct mach_header_64) +
           sizeof(struct segment_command_64) + sizeof(struct encryption_info_command_64));
    expectedTextFileoff = sliceOffset;

    memcpy(working, original, (size_t)size);
    publications = pageMaps = deallocations = 0;
    availablePages = 2;
    assert(decrypt_to_output("input", 42, working, size, &context, "output") == 0);
    assert(publications == 1 && publishedSize == size);
    assert(pageMaps == 2 && deallocations == 2);
    set_expected_output(expected, original, size, sliceOffset);
    assert(memcmp(published, expected, (size_t)size) == 0);
    struct macho_ctx outputContext;
    assert(parse_macho(published, publishedSize, &outputContext) == 0);
    assert(outputContext.cryptid == 0 && outputContext.cryptoff == context.cryptoff);
    assert(outputContext.text_fileoff == context.text_fileoff);
    assert(outputContext.load_commands_end == context.load_commands_end);
    assert(published[sliceOffset + 0x300] == 0x5a);
    if (fat) assert(published[0x300] == 0x6b);

    // The first page has been copied when the second page becomes unavailable.
    memcpy(working, original, (size_t)size);
    publications = pageMaps = deallocations = 0;
    availablePages = 1;
    assert(decrypt_to_output("input", 42, working, size, &context, "output") == -1);
    assert(publications == 0 && deallocations == 1 && pageMaps == 3);

    // A command table changed after parsing must not reach the publisher.
    memcpy(working, original, (size_t)size);
    struct load_command badCommand = {LC_SEGMENT_64, 0};
    memcpy(working + sliceOffset + sizeof(struct mach_header_64),
           &badCommand, sizeof(badCommand));
    publications = pageMaps = deallocations = 0;
    availablePages = 2;
    assert(decrypt_to_output("input", 42, working, size, &context, "output") == -1);
    assert(publications == 0 && pageMaps == 2 && deallocations == 2);
    free(expected);
    free(working);
    free(original);
}

int main(void) {
    memset(decryptedPages[0], 0xa1, PAGE_SIZE);
    memset(decryptedPages[1], 0xa2, PAGE_SIZE);
    verify_one(false);
    verify_one(true);
    uint8_t thin[THIN_SIZE];
    struct macho_ctx context;
    make_thin(thin);
    assert(parse_macho(thin, sizeof(thin), &context) == 0);
    struct mach_header_64 header;
    memcpy(&header, thin, sizeof(header));
    header.ncmds = 3; // The third command runs beyond sizeofcmds.
    memcpy(thin, &header, sizeof(header));
    assert(parse_macho(thin, sizeof(thin), &context) == -1);

    make_thin(thin);
    struct load_command shortSegment = {LC_SEGMENT_64, sizeof(struct load_command)};
    memcpy(thin + sizeof(struct mach_header_64), &shortSegment, sizeof(shortSegment));
    assert(parse_macho(thin, sizeof(thin), &context) == -1);

    make_thin(thin);
    struct load_command zeroSegment = {LC_SEGMENT_64, 0};
    memcpy(thin + sizeof(struct mach_header_64), &zeroSegment, sizeof(zeroSegment));
    assert(parse_macho(thin, sizeof(thin), &context) == -1);

    make_thin(thin);
    memcpy(&header, thin, sizeof(header));
    header.sizeofcmds = sizeof(thin); // Command bytes extend beyond the slice.
    memcpy(thin, &header, sizeof(header));
    assert(parse_macho(thin, sizeof(thin), &context) == -1);

    uint8_t fat[FAT_SIZE];
    make_fat(fat);
    memcpy(&header, fat + FAT_SLICE_OFFSET, sizeof(header));
    header.ncmds = 3;
    memcpy(fat + FAT_SLICE_OFFSET, &header, sizeof(header));
    assert(parse_macho(fat, sizeof(fat), &context) == -1);

    puts("PASS: valid thin/FAT decrypt and bounded commands; malformed input and missing pages block publication");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-decrypt-valid-macho-") as directory:
    source = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    source.write_text(fixture.replace("/* ACTUAL_PARSER */", parser)
                             .replace("/* ACTUAL_DECRYPT */", decrypt))
    subprocess.run([
        "xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
        "-Wno-unused-parameter",
        "-fsanitize=address,undefined", str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=30)
