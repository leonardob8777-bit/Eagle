#!/usr/bin/env python3
"""Run Eagle's actual Mach-O parser against self-referential FAT inputs."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
native = (ROOT / "EagleSources/kexploit/decrypt.m").read_text()
parser = native[native.index("static int parse_macho("):native.index("\nint is_encrypted_path(")]
assert "sliceMagic != MH_MAGIC_64 && sliceMagic != MH_MAGIC" in parser

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <mach-o/loader.h>
#include <mach-o/fat.h>
#include <libkern/OSByteOrder.h>

struct macho_ctx {
    uint32_t cryptid, cryptoff, cryptsize;
    uint64_t text_vmaddr, text_fileoff, text_filesize, binary_size, fat_offset, load_commands_end;
    bool is_64;
    uint32_t ncmds;
};

/* ACTUAL_PARSER */

static void make_fat(uint8_t *buffer, size_t size, uint32_t offset, uint32_t sliceSize) {
    struct fat_header header = { FAT_MAGIC, OSSwapHostToBigInt32(1) };
    struct fat_arch arch = {
        OSSwapHostToBigInt32(CPU_TYPE_ARM64), 0,
        OSSwapHostToBigInt32(offset), OSSwapHostToBigInt32(sliceSize), 0
    };
    memset(buffer, 0, size);
    memcpy(buffer, &header, sizeof(header));
    memcpy(buffer + sizeof(header), &arch, sizeof(arch));
}

int main(void) {
    struct macho_ctx context;
    uint8_t self[sizeof(struct fat_header) + sizeof(struct fat_arch)];
    make_fat(self, sizeof(self), 0, (uint32_t)sizeof(self));
    if (parse_macho(self, sizeof(self), &context) != -1) return 1;

    uint8_t nested[256 + sizeof(self)];
    make_fat(nested, sizeof(nested), 256, (uint32_t)sizeof(self));
    memcpy(nested + 256, self, sizeof(self));
    if (parse_macho(nested, sizeof(nested), &context) != -1) return 2;

    enum { pageSize = 0x4000, thinSize = 0x8000, fatOffset = 0x4000 };
    uint8_t thin[thinSize] = {0};
    struct mach_header_64 header = {0};
    header.magic = MH_MAGIC_64;
    header.ncmds = 2;
    header.sizeofcmds = sizeof(struct segment_command_64) +
                        sizeof(struct encryption_info_command_64);
    struct segment_command_64 segment = {0};
    segment.cmd = LC_SEGMENT_64;
    segment.cmdsize = sizeof(segment);
    memcpy(segment.segname, "__TEXT", 6);
    segment.vmaddr = 0x100000000ULL;
    segment.vmsize = sizeof(thin);
    segment.filesize = sizeof(thin);
    struct encryption_info_command_64 encryption = {0};
    encryption.cmd = LC_ENCRYPTION_INFO_64;
    encryption.cmdsize = sizeof(encryption);
    encryption.cryptoff = pageSize;
    encryption.cryptsize = pageSize;
    encryption.cryptid = 1;
    memcpy(thin, &header, sizeof(header));
    memcpy(thin + sizeof(header), &segment, sizeof(segment));
    memcpy(thin + sizeof(header) + sizeof(segment), &encryption, sizeof(encryption));

    if (parse_macho(thin, sizeof(thin), &context) != 0 ||
        context.cryptoff != pageSize || context.fat_offset != 0 ||
        context.load_commands_end != sizeof(header) + header.sizeofcmds) return 3;

    encryption.cryptoff = 16;
    memcpy(thin + sizeof(header) + sizeof(segment), &encryption, sizeof(encryption));
    if (parse_macho(thin, sizeof(thin), &context) != -1) return 4;
    encryption.cryptoff = pageSize;
    memcpy(thin + sizeof(header) + sizeof(segment), &encryption, sizeof(encryption));

    uint8_t validFat[fatOffset + sizeof(thin)];
    make_fat(validFat, sizeof(validFat), fatOffset, (uint32_t)sizeof(thin));
    memcpy(validFat + fatOffset, thin, sizeof(thin));
    if (parse_macho(validFat, sizeof(validFat), &context) != 0 ||
        context.cryptoff != fatOffset + pageSize || context.text_fileoff != fatOffset ||
        context.fat_offset != fatOffset ||
        context.load_commands_end != fatOffset + sizeof(header) + header.sizeofcmds) return 5;
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-decrypt-fat-") as directory:
    root = Path(directory)
    source = root / "verify.c"
    binary = root / "verify"
    source.write_text(fixture.replace("/* ACTUAL_PARSER */", parser))
    subprocess.run([
        "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
        "-fsanitize=address,undefined", str(source), "-o", str(binary),
    ], check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)
print("PASS: FAT self-reference and nested FAT rejected; thin and valid FAT preserved")
