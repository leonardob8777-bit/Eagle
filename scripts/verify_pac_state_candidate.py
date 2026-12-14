#!/usr/bin/env python3
"""Exercise Eagle's PAC state staging on PC/LR success and injected failures."""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
HEADER = ROOT / "EagleSources/kexploit/TaskRop/EaglePACStateCandidate.h"


def main() -> None:
    assert HEADER.exists()
    source = r'''
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include "EaglePACStateCandidate.h"

typedef struct {
    unsigned calls;
    unsigned failOn;
    uint64_t failure;
} Signer;

static uint64_t sign_address(void *opaque, uint64_t address,
                             uint64_t discriminator) {
    Signer *signer = opaque;
    signer->calls++;
    if (signer->calls == signer->failOn) return signer->failure;
    return address ^ discriminator ^ UINT64_C(0x8000000000000000);
}

static void assert_unchanged(EaglePACStateCandidate current,
                             EaglePACStateCandidate expected) {
    assert(current.flags == expected.flags);
    assert(current.pc == expected.pc);
    assert(current.lr == expected.lr);
}

int main(void) {
    const EaglePACStateCandidate input = {0xF7u, 0x111u, 0x222u};
    const EaglePACStateCandidate sentinel = {0xA5u, 0x333u, 0x444u};
    EaglePACStateCandidate out = sentinel;
    Signer signer = {0};

    assert(eagle_pac_make_state_candidate(&input, &out, 0x100, 0x200,
           0x10, 0x20, 0x70, sign_address, &signer));
    assert(signer.calls == 2);
    assert(out.flags == (input.flags & ~0x70u));
    assert(out.pc == (UINT64_C(0x8000000000000000) ^ 0x100 ^ 0x10));
    assert(out.lr == (UINT64_C(0x8000000000000000) ^ 0x200 ^ 0x20));
    assert_unchanged(input, (EaglePACStateCandidate){0xF7u, 0x111u, 0x222u});

    out = sentinel;
    signer = (Signer){.failOn = 1, .failure = 0};
    assert(!eagle_pac_make_state_candidate(&input, &out, 0x100, 0x200,
           0x10, 0x20, 0x70, sign_address, &signer));
    assert(signer.calls == 1);
    assert_unchanged(out, sentinel);

    out = sentinel;
    signer = (Signer){.failOn = 2, .failure = UINT64_MAX};
    assert(!eagle_pac_make_state_candidate(&input, &out, 0x100, 0x200,
           0x10, 0x20, 0x70, sign_address, &signer));
    assert(signer.calls == 2);
    assert_unchanged(out, sentinel);

    EaglePACStateCandidate alias = input;
    signer = (Signer){.failOn = 2, .failure = 0};
    assert(!eagle_pac_make_state_candidate(&alias, &alias, 0x100, 0x200,
           0x10, 0x20, 0x70, sign_address, &signer));
    assert(signer.calls == 2);
    assert_unchanged(alias, input);

    out = sentinel;
    signer = (Signer){0};
    assert(eagle_pac_make_state_candidate(&input, &out, 0, 0x200,
           0x10, 0x20, 0x70, sign_address, &signer));
    assert(signer.calls == 1 && out.pc == input.pc);

    out = sentinel;
    signer = (Signer){0};
    assert(eagle_pac_make_state_candidate(&input, &out, 0, 0,
           0x10, 0x20, 0x70, sign_address, &signer));
    assert(signer.calls == 0 && out.pc == input.pc && out.lr == input.lr);

    out = sentinel;
    assert(!eagle_pac_make_state_candidate(&input, &out, 0x100, 0x200,
           0x10, 0x20, 0x70, NULL, NULL));
    assert_unchanged(out, sentinel);
    puts("PASS: PAC state candidate publishes PC, LR and flags only after both signatures validate");
    return 0;
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-pac-candidate-") as directory:
        path = Path(directory) / "verify.c"
        binary = Path(directory) / "verify"
        path.write_text(source)
        common = ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
                  "-I", str(HEADER.parent)]
        subprocess.run([*common, str(path), "-o", str(binary)],
                       check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)
        sanitized = Path(directory) / "verify-sanitized"
        subprocess.run([*common, "-fsanitize=address,undefined",
                        "-fno-omit-frame-pointer", str(path), "-o", str(sanitized)],
                       check=True, timeout=60)
        subprocess.run([str(sanitized)], check=True, timeout=30)
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True,
        ).strip()
        subprocess.run([*common, "-target", "arm64e-apple-ios16.0",
                        "-isysroot", sdk, "-fsyntax-only", str(path)],
                       check=True, timeout=60)
    print("PASS: PAC candidate macOS, ASan/UBSan and iPhoneOS arm64e syntax")


if __name__ == "__main__":
    main()
