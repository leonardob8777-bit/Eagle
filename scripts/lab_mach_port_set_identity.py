#!/usr/bin/env python3
"""Exercise member-port identity through a real host Mach port set.

This proves only the macOS receive API behavior. It does not install an iOS
exception handler, sign an exception state, or prove device compatibility.
"""

from pathlib import Path
import subprocess
import tempfile


SOURCE = r"""
#include <mach/mach.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    mach_msg_header_t head;
    uint32_t marker;
} packet;

typedef struct {
    packet payload;
    mach_msg_max_trailer_t trailer;
} receive_buffer;

static int check(kern_return_t result, const char *stage) {
    if (result == KERN_SUCCESS) return 0;
    fprintf(stderr, "%s failed: 0x%x\n", stage, result);
    return 1;
}

static int send_and_receive(mach_port_t set, mach_port_t member, uint32_t marker) {
    packet outgoing = {0};
    outgoing.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    outgoing.head.msgh_size = sizeof(outgoing);
    outgoing.head.msgh_remote_port = member;
    outgoing.head.msgh_id = 4100 + marker;
    outgoing.marker = marker;
    if (check(mach_msg(&outgoing.head, MACH_SEND_MSG, sizeof(outgoing), 0,
                       MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL),
              "mach_msg send")) return 1;

    receive_buffer incoming = {0};
    if (check(mach_msg(&incoming.payload.head, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0,
                       sizeof(incoming), set, 1000, MACH_PORT_NULL),
              "mach_msg receive")) return 1;
    if (incoming.payload.head.msgh_local_port != member ||
        incoming.payload.head.msgh_id != outgoing.head.msgh_id ||
        incoming.payload.marker != marker) {
        fprintf(stderr, "member identity mismatch: expected=0x%x received=0x%x\n",
                member, incoming.payload.head.msgh_local_port);
        return 1;
    }
    return 0;
}

int main(void) {
    mach_port_t self = mach_task_self();
    mach_port_t set = MACH_PORT_NULL;
    mach_port_t first = MACH_PORT_NULL;
    mach_port_t second = MACH_PORT_NULL;
    int result = 1;
    if (check(mach_port_allocate(self, MACH_PORT_RIGHT_PORT_SET, &set),
              "allocate set")) goto done;
    if (check(mach_port_allocate(self, MACH_PORT_RIGHT_RECEIVE, &first),
              "allocate first")) goto done;
    if (check(mach_port_allocate(self, MACH_PORT_RIGHT_RECEIVE, &second),
              "allocate second")) goto done;
    if (check(mach_port_insert_right(self, first, first, MACH_MSG_TYPE_MAKE_SEND),
              "first send right")) goto done;
    if (check(mach_port_insert_right(self, second, second, MACH_MSG_TYPE_MAKE_SEND),
              "second send right")) goto done;
    if (check(mach_port_move_member(self, first, set), "first member")) goto done;
    if (check(mach_port_move_member(self, second, set), "second member")) goto done;
    if (send_and_receive(set, first, 1)) goto done;
    if (send_and_receive(set, second, 2)) goto done;
    result = 0;
    puts("PASS: host Mach port set returns each member in msgh_local_port");
done:
    if (first != MACH_PORT_NULL) {
        mach_port_deallocate(self, first); // inserted send right
        mach_port_mod_refs(self, first, MACH_PORT_RIGHT_RECEIVE, -1);
    }
    if (second != MACH_PORT_NULL) {
        mach_port_deallocate(self, second);
        mach_port_mod_refs(self, second, MACH_PORT_RIGHT_RECEIVE, -1);
    }
    if (set != MACH_PORT_NULL) mach_port_mod_refs(self, set, MACH_PORT_RIGHT_PORT_SET, -1);
    return result;
}
"""


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-mach-port-set-") as temp:
        source = Path(temp) / "identity.c"
        binary = Path(temp) / "identity"
        source.write_text(SOURCE)
        subprocess.run(
            ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
             str(source), "-o", str(binary)],
            check=True,
        )
        subprocess.run([str(binary)], check=True)
    print("Scope: macOS host Mach IPC only; iOS exception behavior unverified")


if __name__ == "__main__":
    main()
