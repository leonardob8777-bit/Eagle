#!/usr/bin/env python3
"""Check RemoteCall's local exception-port rights and exercise Mach cleanup."""

from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
remote = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
exc = (root / app_source_path("kexploit/TaskRop/exc.m")).read_text()

# Both routes create a local pair and transfer the same names into ivars only
# after initial acquisition. Quarantined sessions deliberately retain them.
assert remote.count("mach_port_t firstExceptionPort = createexcport();") == 2
assert remote.count("mach_port_t secondExceptionPort = createexcport();") == 2
assert remote.count("_firstExceptionPort = firstExceptionPort;") == 2
assert remote.count("_secondExceptionPort = secondExceptionPort;") == 2
assert "BOOL retainExceptionPorts = _sessionUnhealthy || _mainThreadHandlerInstalled ||" in remote

names = ("firstExceptionPort", "secondExceptionPort", "_firstExceptionPort", "_secondExceptionPort")
destructors = re.findall(
    r"mach_port_destruct\(mach_task_self_,\s*(\w+),\s*(-?\d+),\s*0\)", remote
)
assert len(destructors) == 36, f"Unexpected exception-port cleanup count: {len(destructors)}"
assert all(name in names and delta == "-1" for name, delta in destructors), destructors
assert not any(f"mach_port_deallocate(mach_task_self_, {name})" in remote for name in names)

create_port = declaration(exc, "mach_port_t createexcport(void) {")
assert "MPO_INSERT_SEND_RIGHT" in create_port
fixture = r'''
#include <mach/mach.h>
#include <mach/mach_port.h>
#include <mach/mach_error.h>
#include <stdio.h>
#include <stdlib.h>

// The iOS-only provisional identity option does not change right counts.
#ifndef MPO_PROVISIONAL_ID_PROT_OPTOUT
#define MPO_PROVISIONAL_ID_PROT_OPTOUT 0
#endif

/* ACTUAL_CREATE_PORT */

static void require_kern(kern_return_t result, const char *stage) {
    if (result == KERN_SUCCESS) return;
    fprintf(stderr, "%s failed: %d\n", stage, result);
    exit(1);
}

int main(void) {
    mach_port_t port = createexcport();
    if (port == MACH_PORT_NULL) return 2;
    mach_port_urefs_t refs = 0;
    require_kern(mach_port_get_refs(mach_task_self(), port, MACH_PORT_RIGHT_SEND, &refs),
                 "get inserted send refs");
    if (refs != 1) return 3;
    require_kern(mach_port_destruct(mach_task_self(), port, -1, 0),
                 "destruct receive and inserted send right");
    mach_port_type_t type = 0;
    if (mach_port_type(mach_task_self(), port, &type) != KERN_INVALID_NAME) return 4;
    puts("PASS: actual createexcport port has one send right; -1 cleanup leaves no name");
    return 0;
}
'''.replace("/* ACTUAL_CREATE_PORT */", create_port)

with tempfile.TemporaryDirectory(prefix="eagle-rc-port-rights-") as directory:
    source = Path(directory) / "port_rights.c"
    binary = Path(directory) / "port_rights"
    source.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         str(source), "-o", str(binary)],
        check=True, timeout=30,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
         "-fsyntax-only", str(source)],
        check=True, timeout=30,
    )

print("PASS: 36 RemoteCall exception-port cleanup sites release their inserted send right")
