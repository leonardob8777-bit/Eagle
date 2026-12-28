// Adapted from Revealer-team/Terminus commit 0d8a848, demo/app/rc_compat.
// GPL-3.0; see EagleSources/licenses/LICENSE_Terminus_GPL3.txt.
#pragma once

#import <Foundation/Foundation.h>
#import <stdint.h>
#import <string.h>
#import <stdlib.h>
#import <unistd.h>
#import <mach/mach.h>

#import "krw.h"

#define gSystemInfo etrc_gSystemInfo
#define rc_compat_init etrc_rc_compat_init
#define kreadbuf etrc_kreadbuf
#define kread64 etrc_kread64
#define kread32 etrc_kread32
#define kread8 etrc_kread8
#define kread16 etrc_kread16
#define kread_ptr etrc_kread_ptr
#define kread_smrptr etrc_kread_smrptr
#define kvtophys etrc_kvtophys
#define proc_self etrc_proc_self
#define proc_task etrc_proc_task
#define task_self etrc_task_self
#define task_get_ipc_port_object etrc_task_get_ipc_port_object
#define task_get_ipc_port_kobject etrc_task_get_ipc_port_kobject
#define jbinfo_initialize_boot_constants etrc_jbinfo_initialize_boot_constants
#define libjailbreak_translation_init etrc_libjailbreak_translation_init

// Minimal shim of the libjailbreak surface used by the RemoteCall code, with
// hardcoded iPhone12,8 / iOS 27.2.1 (24B156) constants.  The spelling of
// ksymbol()/koffsetof()/ksizeof() matches libjailbreak so the ported code is
// unchanged.  Values marked "repo" were cross-checked in the 24B156
// kernelcache/KDK; "live" were verified on device through the KRW proof.
typedef struct { uint64_t allproc; } rc_symbols_t;

typedef struct {
    struct { uint64_t pid, struct_size; } proc;            // pid 0x60 live
    struct { uint64_t itk_space, map, threads, exc_guard, struct_size; } task;
    struct { uint64_t pmap; } vm_map;
    struct { uint64_t ttep; } pmap;
    struct { uint64_t table; } ipc_space;                  // 0x48 repo
    struct { uint64_t object, struct_size; } ipc_entry;    // 0x18 stride repo
    struct { uint64_t kobject; } ipc_port;                 // 0x50 repo
} rc_structs_t;

typedef struct { uint64_t slide; } rc_constants_t;

typedef struct {
    rc_constants_t kernelConstant;
    rc_symbols_t kernelSymbol;
    rc_structs_t kernelStruct;
} rc_system_info_t;

extern rc_system_info_t gSystemInfo;

void rc_compat_init(uint64_t slide);

int kreadbuf(uint64_t va, void *out, size_t len);
uint64_t kread64(uint64_t va);
uint32_t kread32(uint64_t va);
uint8_t kread8(uint64_t va);
uint16_t kread16(uint64_t va);
uint64_t kread_ptr(uint64_t va);
uint64_t kread_smrptr(uint64_t va);
int terminus_kread64_checked(uint64_t va, uint64_t *out);
uint64_t kvtophys(uint64_t va);

uint64_t proc_self(void);
uint64_t proc_task(uint64_t proc);
uint64_t task_self(void);
uint64_t task_get_ipc_port_object(uint64_t task, mach_port_t port);
uint64_t task_get_ipc_port_kobject(uint64_t task, mach_port_t port);

void jbinfo_initialize_boot_constants(void);
void libjailbreak_translation_init(void);

#define kconstant(name) (gSystemInfo.kernelConstant.name)
#define ksymbol(name) \
    (gSystemInfo.kernelSymbol.name ? \
        (gSystemInfo.kernelConstant.slide + gSystemInfo.kernelSymbol.name) : 0)
#define koffsetof(structname, member) (gSystemInfo.kernelStruct.structname.member)
#define ksizeof(structname) (gSystemInfo.kernelStruct.structname.struct_size)
