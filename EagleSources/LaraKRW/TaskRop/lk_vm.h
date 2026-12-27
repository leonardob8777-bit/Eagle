#include "../LaraKRW_prefix.h"
//
//  vm.h
//  lara
//
//  Ported from kernel-exploit helper
//

#ifndef vm_h
#define vm_h

#include "lk_RemoteCall.h"

struct vmobj {
    uint64_t vmAddress;
    uint64_t address;
    uint64_t objectOffset;
    uint64_t entryOffset;
};

struct vmpackingparams {
    uint64_t vmpp_base;
    uint8_t  vmpp_bits;
    uint8_t  vmpp_shift;
    uint8_t  vmpp_base_relative;
};

// 24A435 / iOS 27.0 vm_map_entry layout (type encoding
// ^{vm_map_entry=...} size 0x40; vm_map_enter_impl 0xfffffff00acac450 writes
// the object to entry+0x28, vm_map_protect 0xfffffff00acb1560 reads it there).
// +0x28 is a 64-bit TAGGED pointer, NOT the old 31-bit packed vm_page object:
//   raw == 0        : VM_OBJECT_NULL (unfaulted anonymous mapping)
//   raw & 3 == 0    : direct vm_object* (raw & ~3)
//   raw == 1        : kernel_object_default sentinel
//   raw & 3 == 3    : submap (raw & ~3, stored as submap | 3)
struct vmmapentry {
    uint32_t vme_lock;         // 0x00 vm_entry_lock
    uint32_t pad04;            // 0x04 packed prev/waiters bitfields
    uint64_t vme_next;         // 0x08
    uint64_t vme_start;        // 0x10
    uint64_t vme_end;          // 0x18
    uint32_t field_20;         // 0x20 bitfields (not used for object lookup)
    uint32_t vme_atomic_ctx;   // 0x24 bit0 = vme_atomic (vm_map_protect 0xacb1804)
    uint64_t vme_object_value; // 0x28 64-bit tagged object/submap pointer
    uint64_t vme_alias_offset; // 0x30 alias:12 | offset:52 (offset bytes = & ~0xfff)
    uint32_t vme_flags;        // 0x38 protection bits 4..6, maxprot bits 8..11
    uint16_t wired_count;      // 0x3c
    uint16_t user_wired_count; // 0x3e
};

uint64_t vmmapgetheader(uint64_t vmmapptr);
uint64_t vmmapheadergetfirstentry(uint64_t vmheaderptr);
uint64_t vmmapentrygetnextentry(uint64_t vmentryptr);
uint32_t vm_header_get_nentries(uint64_t vmheaderptr);
void vmentrygetrange(uint64_t vmentryptr, uint64_t *startaddrout, uint64_t *endaddrout);
void vmmapiterateentries(uint64_t vmmapptr, void (^itblock)(uint64_t start, uint64_t end, uint64_t entry, BOOL *stop));
uint64_t vmmapfindentry(uint64_t vmmapptr, uint64_t address);

struct vmobj vmgetobject(uint64_t map, uint64_t address);
struct vmshmem vmcreateshmemwithobj(struct vmobj *object);
struct vmshmem vmmapremotepage(uint64_t vmMap, uint64_t address);

// True when `address` resolves to a vm_map_entry whose +0x28 tagged object is
// raw 0 (VM_OBJECT_NULL): a freshly mmap'd anonymous page that has not faulted
// yet.  `out_prot` receives entry->protection (VM_PROT_* bits 4..6 of +0x38).
bool vmmapentryneedsfault(uint64_t vmMap, uint64_t address, uint32_t *out_prot);

bool VM_PACKING_IS_BASE_RELATIVE(struct vmpackingparams *p);
uint64_t vmunpackptr(uint64_t packed, struct vmpackingparams *params);
uint64_t vmpackptr(uint64_t ptr, struct vmpackingparams *params);

#endif /* vm_h */
