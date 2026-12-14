#!/usr/bin/env python3
"""Characterize the pathname gap between Eagle's real preflight and XPF.

The fixture compiles the production preflight on macOS and models only the
included libxpf's first open(path, O_RDONLY). It never starts XPF or a kernel
exploit, and is intentionally not a passing safety gate for an iPhone.
"""

from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
OFFSETS = ROOT / "EagleSources/kexploit/offsets.m"
UTILS = ROOT / "EagleSources/kexploit/utils.m"
XPF = ROOT / "EagleSources/lib/libxpf.dylib"


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")


def main() -> None:
    offsets = OFFSETS.read_text()
    utils = UTILS.read_text()
    preflight = declaration(offsets, "static bool kernelcachefilepreflight(NSString *path, bool requireIMG4) {")
    resolver = declaration(offsets, "bool resolvekernoffsets(NSString *kcpath) {")
    initializer = declaration(utils, "void init_offsets(void) {")
    assert resolver.index("kernelcachefilepreflight(kcpath, false)") < resolver.index(
        "xpf_start_with_kernel_path(kcpath.UTF8String)"
    )
    assert initializer.index("lstat(kcpath.fileSystemRepresentation") < initializer.index(
        "xpf_start_with_kernel_path(kcpath.UTF8String)"
    )

    # The shipped arm64e libxpf accepts a pathname and opens it again. Keep
    # this assertion tied to the binary under test, not an assumed upstream.
    assembly = subprocess.check_output(
        ["xcrun", "llvm-objdump", "--disassemble", str(XPF)], text=True
    )
    start = assembly.index("_xpf_start_with_kernel_path:")
    entry = assembly[start:start + 2200]
    entry_lines = entry.splitlines()
    open_line = next(index for index, line in enumerate(entry_lines) if "_open" in line)
    assert re.search(r"mov\s+w1, #0x0", entry_lines[open_line - 1]), (
        "Shipped XPF no longer opens the pathname with O_RDONLY"
    )
    assert open_line < next(index for index, line in enumerate(entry_lines) if "_fstat" in line)
    assert open_line < next(index for index, line in enumerate(entry_lines) if "_mmap" in line)

    fixture = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <fcntl.h>
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>

/* PRODUCTION_PREFLIGHT */

static void createCache(NSString *path, uint8_t marker) {
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    assert(fd >= 0);
    uint8_t image[8] = {0x30, 0x84, 0, 0, 0, 4, marker, 0x5a};
    assert(write(fd, image, sizeof(image)) == (ssize_t)sizeof(image));
    assert(close(fd) == 0);
}

static uint8_t modeledXPFOpen(NSString *path, struct stat *opened) {
    // The shipped XPF entry uses open(path, O_RDONLY), fstat and mmap. This
    // model stops after open/fstat/read; it never invokes the iOS-only dylib.
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    assert(fd >= 0);
    assert(fstat(fd, opened) == 0);
    uint8_t image[8] = {0};
    assert(read(fd, image, sizeof(image)) == (ssize_t)sizeof(image));
    assert(close(fd) == 0);
    return image[6];
}

int main(int argc, const char *argv[]) {
    assert(argc == 2);
    @autoreleasepool {
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        NSString *active = [root stringByAppendingPathComponent:@"kernelcache"];
        NSString *parked = [root stringByAppendingPathComponent:@"parked"];
        NSString *replacement = [root stringByAppendingPathComponent:@"replacement"];
        NSString *openedReplacement = [root stringByAppendingPathComponent:@"opened-replacement"];

        createCache(active, 0xa1);
        createCache(replacement, 0xb2);
        struct stat checked;
        assert(lstat(active.fileSystemRepresentation, &checked) == 0);
        assert(kernelcachefilepreflight(active, true));
        struct stat opened;
        assert(modeledXPFOpen(active, &opened) == 0xa1);
        assert(opened.st_dev == checked.st_dev && opened.st_ino == checked.st_ino);
        assert(rename(active.fileSystemRepresentation, parked.fileSystemRepresentation) == 0);
        assert(rename(replacement.fileSystemRepresentation, active.fileSystemRepresentation) == 0);
        assert(modeledXPFOpen(active, &opened) == 0xb2);
        assert(opened.st_dev != checked.st_dev || opened.st_ino != checked.st_ino);
        // An A→B→A sequence also defeats inode checks made before and after
        // the XPF call: both pathname checks see A, but XPF opened B.
        assert(rename(active.fileSystemRepresentation, openedReplacement.fileSystemRepresentation) == 0);
        assert(rename(parked.fileSystemRepresentation, active.fileSystemRepresentation) == 0);
        struct stat checkedAgain;
        assert(lstat(active.fileSystemRepresentation, &checkedAgain) == 0);
        assert(checkedAgain.st_dev == checked.st_dev && checkedAgain.st_ino == checked.st_ino);

        assert(unlink(active.fileSystemRepresentation) == 0);
        createCache(active, 0xc3);
        NSString *symlinkTarget = [root stringByAppendingPathComponent:@"symlink-target"];
        NSString *parkedSecond = [root stringByAppendingPathComponent:@"parked-second"];
        createCache(symlinkTarget, 0xd4);
        assert(kernelcachefilepreflight(active, true));
        assert(rename(active.fileSystemRepresentation, parkedSecond.fileSystemRepresentation) == 0);
        assert(symlink(symlinkTarget.fileSystemRepresentation, active.fileSystemRepresentation) == 0);
        assert(modeledXPFOpen(active, &opened) == 0xd4);
        puts("REPRODUCED: A-B-A pathname checks can match while XPF opens B; symlink substitution also follows target");
    }
    return 0;
}
'''
    fixture = fixture.replace("/* PRODUCTION_PREFLIGHT */", preflight)
    with tempfile.TemporaryDirectory(prefix="eagle-xpf-path-substitution-") as directory:
        source = Path(directory) / "checks.m"
        executable = Path(directory) / "checks"
        source.write_text(fixture)
        subprocess.run(
            ["xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
             str(source), "-framework", "Foundation", "-o", str(executable)],
            check=True, timeout=60,
        )
        subprocess.run([str(executable), directory], check=True, timeout=15)


if __name__ == "__main__":
    main()
