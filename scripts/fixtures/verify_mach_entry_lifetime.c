#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach/vm_map.h>
#include <stdio.h>

int main(void) {
    const mach_vm_size_t size = vm_page_size;
    mach_vm_address_t original = 0;
    kern_return_t rc = mach_vm_allocate(mach_task_self(), &original, size, VM_FLAGS_ANYWHERE);
    if (rc != KERN_SUCCESS) { fprintf(stderr, "allocate %d\n", rc); return 1; }
    *(volatile unsigned long long *)original = 0x12345678abcdefULL;
    memory_object_size_t entry_size = size;
    mach_port_t entry = MACH_PORT_NULL;
    rc = mach_make_memory_entry_64(mach_task_self(), &entry_size, original,
                                   VM_PROT_READ | VM_PROT_WRITE, &entry, MACH_PORT_NULL);
    if (rc != KERN_SUCCESS) { fprintf(stderr, "entry %d\n", rc); return 2; }
    mach_vm_address_t mapped = 0;
    rc = mach_vm_map(mach_task_self(), &mapped, size, 0, VM_FLAGS_ANYWHERE,
                     entry, 0, FALSE, VM_PROT_READ | VM_PROT_WRITE,
                     VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE);
    if (rc != KERN_SUCCESS) { fprintf(stderr, "map %d\n", rc); return 3; }
    rc = mach_port_deallocate(mach_task_self(), entry);
    if (rc != KERN_SUCCESS) { fprintf(stderr, "port deallocate %d\n", rc); return 4; }
    rc = mach_vm_deallocate(mach_task_self(), original, size);
    if (rc != KERN_SUCCESS) { fprintf(stderr, "original deallocate %d\n", rc); return 5; }
    if (*(volatile unsigned long long *)mapped != 0x12345678abcdefULL) return 6;
    *(volatile unsigned long long *)mapped = 0x98765fedcbaULL;
    if (*(volatile unsigned long long *)mapped != 0x98765fedcbaULL) return 7;
    rc = mach_vm_deallocate(mach_task_self(), mapped, size);
    if (rc != KERN_SUCCESS) { fprintf(stderr, "mapped deallocate %d\n", rc); return 8; }
    puts("PASS: mapping remains valid after entry right and original mapping released");
    return 0;
}
