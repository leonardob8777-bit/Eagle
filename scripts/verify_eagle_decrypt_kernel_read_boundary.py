#!/usr/bin/env python3
"""Verify the decrypt read seam preserves the existing DarkSword calls.

The source comparison protects the native decrypt flow; the compiled fixture
checks that the immutable adapter forwards each primitive without conversion.
Neither check claims another engine or a physical decrypt has been tested.
"""

import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "EagleSources/kexploit"
BASELINE = "7112ae00"
DECRYPT = "EagleSources/kexploit/decrypt.m"


def verify_source_parity() -> None:
    previous = subprocess.check_output(
        ["git", "show", f"{BASELINE}:{DECRYPT}"], cwd=ROOT, text=True
    )
    current = (ROOT / DECRYPT).read_text()
    replacements = {
        '#import "EagleDecryptKernelReadAccess.h"': '#import "darksword.h"',
        "eagle_decrypt_kernel_read_access()->isReady(": "ds_is_ready(",
        "eagle_decrypt_kernel_read_access()->read32(": "ds_kread32(",
        "eagle_decrypt_kernel_read_access()->read64(": "ds_kread64(",
    }
    for new, old in replacements.items():
        assert new in current, f"missing decrypt contract call: {new}"
        current = current.replace(new, old)
    assert current == previous, "native decrypt flow changed beyond the read seam"


def verify_adapter_forwarding() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-decrypt-read-") as directory:
        temp = Path(directory)
        for name in (
            "EagleDecryptKernelReadAccess.h",
            "EagleDarkSwordDecryptKernelReadAccess.m",
        ):
            (temp / name).write_bytes((NATIVE / name).read_bytes())
        (temp / "darksword.h").write_text(
            """#include <stdbool.h>
#include <stdint.h>
bool ds_is_ready(void);
uint32_t ds_kread32(uint64_t address);
uint64_t ds_kread64(uint64_t address);
"""
        )
        (temp / "fixture.c").write_text(
            """#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include "EagleDecryptKernelReadAccess.h"

static int ready_calls, read32_calls, read64_calls;
bool ds_is_ready(void) { ready_calls++; return false; }
uint32_t ds_kread32(uint64_t address) {
    read32_calls++;
    assert(address == 0x1234);
    return 0xfeedfacf;
}
uint64_t ds_kread64(uint64_t address) {
    read64_calls++;
    assert(address == 0x5678);
    return 0x1122334455667788ULL;
}

int main(void) {
    const EagleDecryptKernelReadAccess *access = eagle_decrypt_kernel_read_access();
    assert(access != 0);
    assert(access == eagle_decrypt_kernel_read_access());
    assert(access->isReady() == false);
    assert(access->read32(0x1234) == 0xfeedfacf);
    assert(access->read64(0x5678) == 0x1122334455667788ULL);
    assert(ready_calls == 1 && read32_calls == 1 && read64_calls == 1);
    return 0;
}
"""
        )
        binary = temp / "fixture"
        subprocess.run(
            [
                "clang", "-std=gnu17", "-Wall", "-Wextra", "-Werror",
                "-x", "c", str(temp / "EagleDarkSwordDecryptKernelReadAccess.m"),
                str(temp / "fixture.c"), "-o", str(binary),
            ], check=True, cwd=ROOT
        )
        subprocess.run([str(binary)], check=True, cwd=ROOT)


if __name__ == "__main__":
    verify_source_parity()
    verify_adapter_forwarding()
    print("PASS: decrypt read seam matches baseline; adapter forwards exact primitives")
