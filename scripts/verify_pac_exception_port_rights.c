#include <mach/mach.h>
#include <mach/mach_port.h>
#include <stdio.h>
#include <stdlib.h>

static void require_kern(kern_return_t result, const char *operation) {
    if (result == KERN_SUCCESS) return;
    fprintf(stderr, "%s failed: %d\n", operation, result);
    exit(1);
}

int main(void) {
    mach_port_options_t options = {
        .flags = MPO_INSERT_SEND_RIGHT,
    };
    mach_port_t port = MACH_PORT_NULL;
    require_kern(mach_port_construct(mach_task_self(), &options, 0, &port), "construct");

    mach_port_urefs_t refs = 0;
    require_kern(mach_port_get_refs(mach_task_self(), port, MACH_PORT_RIGHT_SEND, &refs),
                 "get send refs");
    if (refs != 1) return 2;

    require_kern(mach_port_destruct(mach_task_self(), port, 0, 0), "destruct receive only");
    require_kern(mach_port_get_refs(mach_task_self(), port, MACH_PORT_RIGHT_DEAD_NAME, &refs),
                 "get dead-name refs");
    if (refs != 1) return 3;
    require_kern(mach_port_deallocate(mach_task_self(), port), "clean first dead name");

    port = MACH_PORT_NULL;
    require_kern(mach_port_construct(mach_task_self(), &options, 0, &port), "construct again");
    require_kern(mach_port_destruct(mach_task_self(), port, -1, 0), "destruct both rights");
    mach_port_type_t type = 0;
    if (mach_port_type(mach_task_self(), port, &type) != KERN_INVALID_NAME) return 4;

    puts("PASS: Mach receive destruction needs srdelta -1 for inserted send right");
    return 0;
}
