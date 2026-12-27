#include "LaraKRW_prefix.h"
//
//  utils.m
//  lara
//
//  Created by ruter on 25.03.26.
//

#import "lk_utils.h"
#import "krw_bridge.h"
#include "libkrw.h"
#import "xpf.h"
#import "lk_offsets.h"
#import "pe/lk_xpaci.h"
#include "offsets_profile.h"

#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <stdio.h>
#import <stdarg.h>
#import <unistd.h>
#import <fcntl.h>
#import <string.h>
#import <sys/types.h>
#import <mach-o/dyld.h>
#import <sys/mount.h>
#include <sys/sysctl.h>
#include <stdint.h>
#include <stdbool.h>

#define TASK_EXC_GUARD_MP_DELIVER   0x10
#define TASK_EXC_GUARD_MP_CORPSE    0x40
#define TASK_EXC_GUARD_MP_FATAL     0x80

extern int proc_name(int pid, void *buffer, uint32_t buffersize);

#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE (4 * PATH_MAX)
#endif

#define P_DISABLE_ASLR 0x00001000

uint32_t PROC_PID_OFFSET;
uint32_t PROC_UID_OFFSET = 0;
uint32_t PROC_GID_OFFSET = 0;
uint32_t PROC_PREV_OFFSET;
uint32_t PROC_PFLAG_OFFSET;
uint32_t TASK_TNEXT_OFFSET;
uint32_t THREAD_MUPCB_OFFSET;

struct arm_saved_state64 {
  uint64_t x[29];
  uint64_t fp;
  uint64_t lr;
  uint64_t sp;
  uint64_t pc;
  uint32_t cpsr;
  uint32_t aspsr;
  uint64_t far;
  uint32_t esr;
  uint32_t exception;
  uint64_t jophash;
};

static NSString *kerncachepath(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"kernelcache"];
}

void init_offsets(void) {
    PROC_PID_OFFSET = off_proc_p_pid;
    PROC_PREV_OFFSET = off_proc_p_list_le_prev;
    PROC_PFLAG_OFFSET = off_proc_p_flag;
    TASK_TNEXT_OFFSET = off_task_threads_next;
    THREAD_MUPCB_OFFSET = off_thread_machine_upcb;
    printf("(utils) profile offsets: pid=0x%x next=0x%x upcb=0x%x pflag=0x%x\n",
           PROC_PID_OFFSET, TASK_TNEXT_OFFSET, THREAD_MUPCB_OFFSET, PROC_PFLAG_OFFSET);
}

static NSString *const kkernprocoffset = @"lara.kernprocoff";
static NSString *const kallprocoffset = @"lara.allprocoff";

static inline uint32_t proc_name_offset(void) {
    return off_proc_p_name;
}

static inline uint32_t proc_next_offset(void) {
    return off_proc_p_list_le_next;
}

static bool is_kptr(uint64_t p) {
    return lara_profile_is_kptr(p);
}

static inline uint64_t signptr(uint64_t v) {
    return lara_profile_preserve_ptr(v);
}

// Match libkrw krw_norm_ptr(): canonicalize the address and preserve the
// wide-VA low-nibble MTE tag; never run XPACI on an already tagged pointer.
static inline uint64_t retag_ptr(uint64_t raw) {
    return lara_profile_preserve_ptr(raw);
}

#define S(x) (retag_ptr((uint64_t)(x)))

// Follow unsigned pointer fields on wide VA using the profile's logical
// low-nibble MTE tag form (bits 63:60 canonical 0xf, tag bits 59:56).
static inline uint64_t list_next_ptr(uint64_t raw, int *ok) {
    uint64_t p = retag_ptr(raw);
    if (ok) *ok = lara_profile_is_logical_kptr(p) && is_kptr(p) ? 1 : 0;
    return p;
}

static bool kread64_retry(uint64_t addr, uint64_t *out, int tries) {
    for (int t = 0; t < tries; t++) {
        if (ds_kread64_checked(addr, out)) return true;
        if (t + 1 < tries) usleep(50000);
    }
    return false;
}

static void utils_log_file(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void utils_log_file(const char *fmt, ...) {
    static int fd = -2;
    if (fd == -2) {
        fd = -1;
        @autoreleasepool {
            NSArray<NSString *> *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
            NSString *docs = dirs.firstObject;
            if (docs.length != 0) {
                NSString *path = [docs stringByAppendingPathComponent:@"lara.log"];
                fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
            }
        }
    }
    if (fd < 0) return;

    char message[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(message, sizeof(message), fmt, ap);
    va_end(ap);

    char line[1150];
    int len = snprintf(line, sizeof(line), "(utils) %s\n", message);
    if (len <= 0) return;
    if (len >= (int)sizeof(line)) len = (int)sizeof(line) - 1;
    write(fd, line, (size_t)len);
    fsync(fd);
}

static uint64_t loadkernproc(void) {
    NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:kkernprocoffset];
    if (!n) return 0;
    return (uint64_t)n.unsignedLongLongValue;
}

static uint64_t loadallproc(void) {
    NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:kallprocoffset];
    if (!n) return 0;
    return (uint64_t)n.unsignedLongLongValue;
}

static uint64_t kernprocaddress(void) {
    uint64_t offset = loadkernproc();
    if (offset != 0) {
        return ds_get_kernel_base() + offset;
    }

    uint64_t kernslide = ds_get_kernel_slide();
    uint64_t kp = ksym("kernproc");
    if (kp) return kp;
    return 0;
}

static uint64_t allprocaddress(void) {
    uint64_t offset = loadallproc();
    if (offset != 0) {
        return ds_get_kernel_base() + offset;
    }

    uint64_t ap = ksym("allproc");
    if (ap) return ap;
    return 0;
}

static uint64_t kernproc_head(void) {
    uint64_t kernprocaddr = kernprocaddress();
    if (!is_kptr(kernprocaddr)) {
        utils_log_file("kernproc address invalid: 0x%llx", kernprocaddr);
        return 0;
    }

    uint64_t kernproc = S(ds_kread64(kernprocaddr));
    if (!is_kptr(kernproc)) {
        utils_log_file("kernproc invalid: addr=0x%llx value=0x%llx", kernprocaddr, kernproc);
        return 0;
    }
    return kernproc;
}

static uint64_t allproc_head(void) {
    uint64_t allprocaddr = allprocaddress();
    if (!is_kptr(allprocaddr)) {
        utils_log_file("allproc address invalid: 0x%llx", allprocaddr);
        return 0;
    }

    uint64_t allproc = S(ds_kread64(allprocaddr));
    if (!is_kptr(allproc)) {
        utils_log_file("allproc invalid: addr=0x%llx value=0x%llx", allprocaddr, allproc);
        return 0;
    }
    return allproc;
}

bool islcruntime(void) {
    static int cached_result = -1;
    if (cached_result != -1) {
        return cached_result == 1;
    }

    NSString *appInfoPath = [[NSBundle mainBundle] pathForResource:@"LCAppInfo" ofType:@"plist"];
    cached_result = appInfoPath != nil ? 1 : 0;
    return cached_result == 1;
}

static size_t procnamecandidates(char names[][64], size_t max_count) {
    size_t count = 0;

    char host_name[64] = {0};
    if (proc_name(getpid(), host_name, sizeof(host_name)) > 0 && host_name[0] != '\0') {
        snprintf(names[count], sizeof(names[count]), "%s", host_name);
        count++;
    }

    if (count < max_count) {
        char executable_path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        uint32_t length = sizeof(executable_path);
        if (_NSGetExecutablePath(executable_path, &length) == 0) {
            const char *guest_name = strrchr(executable_path, '/');
            guest_name = guest_name ? guest_name + 1 : executable_path;
            if (guest_name && guest_name[0] != '\0') {
                bool duplicate = false;
                for (size_t i = 0; i < count; i++) {
                    if (strncmp(names[i], guest_name, sizeof(names[i])) == 0) {
                        duplicate = true;
                        break;
                    }
                }
                if (!duplicate) {
                    snprintf(names[count], sizeof(names[count]), "%s", guest_name);
                    count++;
                }
            }
        }
    }

    return count;
}

static uint64_t checkprocforpid(uint64_t candidate, pid_t pid, const char *src, uint32_t off) {
    if (!is_kptr(candidate)) {
        return 0;
    }

    uint32_t pid_offsets[1] = { PROC_PID_OFFSET };
    for (size_t i = 0; i < 1; i++) {
        uint32_t current_pid = ds_kread32(candidate + pid_offsets[i]);
        if (current_pid == (uint32_t)pid) {
            printf("(utils) found self proc via %s+0x%x -> 0x%llx pid=%d (pidoff=0x%x)\n",
                   src, off, candidate, current_pid, pid_offsets[i]);
            return candidate;
        }
    }

    return 0;
}

static uint64_t procbysock(void) {
    uint64_t rw_pcb = ds_get_rw_socket_pcb();
    if (!is_kptr(rw_pcb)) {
        utils_log_file("rw_socket_pcb invalid: 0x%llx", rw_pcb);
        printf("(utils) rw_socket_pcb invalid: 0x%llx\n", rw_pcb);
        return 0;
    }

    pid_t ourpid = getpid();
    utils_log_file("socket fallback: pcb=0x%llx pid=%d", rw_pcb, ourpid);
    printf("(utils) socket fallback: pcb=0x%llx pid=%d\n", rw_pcb, ourpid);

    uint8_t pcbbuf[0x200];
    utils_log_file("socket fallback: reading pcb buffer");
    ds_kread(rw_pcb, pcbbuf, sizeof(pcbbuf));
    utils_log_file("socket fallback: pcb buffer read");
    for (uint32_t off = 0; off < sizeof(pcbbuf); off += 8) {
        uint64_t candidate = S(*(uint64_t *)(pcbbuf + off));
        uint64_t proc = checkprocforpid(candidate, ourpid, "pcb", off);
        if (proc != 0) {
            return proc;
        }
    }

    uint64_t sock = 0;
    for (uint32_t sock_offset = 0x10; sock_offset <= 0x50; sock_offset += 0x08) {
        uint64_t candidate = S(ds_kread64(rw_pcb + sock_offset));
        if (!is_kptr(candidate)) {
            continue;
        }

        for (uint32_t backptr_offset = 0; backptr_offset <= 0x30; backptr_offset += 0x08) {
            uint64_t backptr = S(ds_kread64(candidate + backptr_offset));
            if (backptr == rw_pcb) {
                sock = candidate;
                printf("(utils) socket found via pcb+0x%x = 0x%llx (backptr at +0x%x)\n",
                       sock_offset, sock, backptr_offset);
                break;
            }
        }

        if (sock != 0) {
            break;
        }
    }

    if (!sock) {
        uint64_t candidate = S(ds_kread64(rw_pcb + 0x40));
        if (is_kptr(candidate)) {
            sock = candidate;
            printf("(utils) socket via fixed pcb+0x40 = 0x%llx\n", sock);
        }
    }

    if (!is_kptr(sock)) {
        printf("(utils) socket scan found nothing (pcb=0x%llx sock=0x%llx)\n", rw_pcb, sock);
        return 0;
    }

    uint8_t sockbuf[0x300];
    ds_kread(sock, sockbuf, sizeof(sockbuf));
    for (uint32_t off = 0; off < sizeof(sockbuf); off += 8) {
        uint64_t candidate = S(*(uint64_t *)(sockbuf + off));
        uint64_t proc = checkprocforpid(candidate, ourpid, "sock", off);
        if (proc != 0) {
            return proc;
        }
    }

    for (uint32_t off = 0; off < sizeof(sockbuf); off += 8) {
        uint64_t pointer = S(*(uint64_t *)(sockbuf + off));
        if (!is_kptr(pointer)) {
            continue;
        }

        uint8_t inner[0x100];
        ds_kread(pointer, inner, sizeof(inner));
        for (uint32_t inner_offset = 0; inner_offset < sizeof(inner); inner_offset += 8) {
            uint64_t candidate = S(*(uint64_t *)(inner + inner_offset));
            uint64_t proc = checkprocforpid(candidate, ourpid, "sock->ptr", off);
            if (proc != 0) {
                return proc;
            }
        }
    }

    printf("(utils) socket scan found nothing (pcb=0x%llx sock=0x%llx)\n", rw_pcb, sock);
    return 0;
}

static uint64_t procbysock_hardcoded(void) {
    uint64_t rw_pcb = ds_get_rw_socket_pcb();
    if (!is_kptr(rw_pcb)) {
        utils_log_file("socket hardcoded: invalid pcb=0x%llx", rw_pcb);
        printf("(utils) rw_socket_pcb invalid: 0x%llx\n", rw_pcb);
        return 0;
    }

    utils_log_file("socket hardcoded: pcb=0x%llx", rw_pcb);
    uint64_t rwSocketAddr = ds_kread64(rw_pcb + off_inpcb_inp_socket);
    if (!is_kptr(rwSocketAddr)) {
        utils_log_file("socket hardcoded: invalid socket=0x%llx", rwSocketAddr);
        printf("(utils) socket hardcoded: invalid socket=0x%llx\n", rwSocketAddr);
        return 0;
    }

    utils_log_file("socket hardcoded: socket=0x%llx", rwSocketAddr);
    uint64_t current_thread = ds_kread64(rwSocketAddr + off_socket_so_background_thread);
    if (!is_kptr(current_thread)) {
        utils_log_file("socket hardcoded: invalid thread=0x%llx", current_thread);
        printf("(utils) socket hardcoded: invalid thread=0x%llx\n", current_thread);
        return 0;
    }

    utils_log_file("socket hardcoded: thread=0x%llx", current_thread);
    uint64_t current_thread_ro = thread_get_t_tro(current_thread);
    if (!is_kptr(current_thread_ro)) {
        utils_log_file("socket hardcoded: invalid thread_ro=0x%llx", current_thread_ro);
        printf("(utils) socket hardcoded: invalid thread_ro=0x%llx\n", current_thread_ro);
        return 0;
    }

    utils_log_file("socket hardcoded: thread_ro=0x%llx", current_thread_ro);
    uint64_t proc = ds_kread64(current_thread_ro + off_thread_ro_tro_proc);
    uint64_t checked_proc = checkprocforpid(proc, getpid(), "thread_ro", off_thread_ro_tro_proc);
    if (!checked_proc) {
        utils_log_file("socket hardcoded: proc candidate failed pid check raw=0x%llx", proc);
        printf("(utils) socket hardcoded: proc candidate failed pid check raw=0x%llx\n", proc);
        return 0;
    }

    utils_log_file("found self proc via socket hardcoded -> 0x%llx", checked_proc);
    printf("(utils) found self proc via socket hardcoded -> 0x%llx\n", checked_proc);
    return checked_proc;
}

uint64_t procbypid(pid_t targetpid) {
    if (!kernel_base) {
        printf("(utils) kernel R/W not ready\n");
        return 0;
    }

    static pid_t cached_self_pid = -1;
    static uint64_t cached_self_proc = 0;
    static uint64_t cached_launchd_proc = 0;
    if (targetpid == 1 && is_kptr(cached_launchd_proc)) {
        return cached_launchd_proc;
    }
    if (targetpid == cached_self_pid && is_kptr(cached_self_proc)) {
        return cached_self_proc;
    }

    uint64_t heads[2] = { allproc_head(), kernproc_head() };
    uint32_t pid_offsets[1] = { off_proc_p_pid };
    for (size_t head_index = 0; head_index < 2; head_index++) {
        uint64_t proc = heads[head_index];
        utils_log_file("procbypid start: pid=%d source=%s head=0x%llx",
                       targetpid, head_index == 0 ? "allproc" : "kernproc", proc);
        for (int iter = 0; is_kptr(proc) && iter < 1024; iter++) {
            for (size_t i = 0; i < 1; i++) {
                uint32_t curPid = ds_kread32(proc + pid_offsets[i]);
                if (curPid == (uint32_t)targetpid) {
                    utils_log_file("found proc via %s list -> 0x%llx pid=%d pidoff=0x%x",
                                   head_index == 0 ? "allproc" : "kernproc",
                                   proc, targetpid, pid_offsets[i]);
                    if (targetpid == 1) {
                        cached_launchd_proc = proc;
                    } else if (targetpid == getpid()) {
                        cached_self_pid = targetpid;
                        cached_self_proc = proc;
                    }
                    return proc;
                }
            }

            uint64_t raw_next = 0;
            if (!kread64_retry(proc + off_proc_p_list_le_next, &raw_next, 3)) break;
            int ok_next = 0;
            uint64_t next = list_next_ptr(raw_next, &ok_next);
            if (!ok_next || !is_kptr(next) || next == proc) {
                utils_log_file("procbypid walk stop: raw_next=0x%llx next=0x%llx ok=%d iter safe",
                               raw_next, next, ok_next);
                break;
            }
            proc = next;
        }
    }

    utils_log_file("procbypid failed: pid=%d", targetpid);
    return 0;
}

uint64_t ourproc(void) {
    uint64_t proc = procbysock_hardcoded();
    if (proc != 0) {
        return proc;
    }

    proc = procbysock();
    if (proc != 0) {
        return proc;
    }

    if (islcruntime()) {
        printf("(utils) lc proc lookup failed\n");
        return 0;
    }

    proc = procbypid(getpid());
    if (proc != 0) {
        return proc;
    }

    utils_log_file("ourproc lookup failed");
    printf("(utils) ourproc lookup failed\n");
    return 0;
}

uint64_t taskbyproc(uint64_t procaddr) {
    if (!is_kptr(procaddr)) {
        return 0;
    }
    uint64_t raw_ro = 0;
    if (!kread64_retry(procaddr + off_proc_p_proc_ro, &raw_ro, 3)) return 0;
    uint64_t p_proc_ro = S(raw_ro);
    if (!is_kptr(p_proc_ro)) {
        return 0;
    }
    uint64_t raw_task = 0;
    if (!kread64_retry(p_proc_ro + off_proc_ro_pr_task, &raw_task, 3)) return 0;
    return S(raw_task);
}

typedef struct { char data[40]; } StringWrapper;
StringWrapper proc_get_p_name(uint64_t proc) {
    StringWrapper procNameTmp = {0};
    if(!proc)   return procNameTmp;
    memset(procNameTmp.data, 0, 40);
    uint64_t off = off_proc_p_name & 0x7;
    ds_kreadbuf(proc + off_proc_p_name - off, &procNameTmp.data, 40);
    memmove(procNameTmp.data, procNameTmp.data + off, 40 - off);
    procNameTmp.data[32] = '\0';
    return procNameTmp;
}

// Returns 1 match, 0 mismatch, -1 transient read failure.
static int proc_name_matches_fast(uint64_t proc, const char *name) {
    if (!is_kptr(proc) || !name) return 0;
    size_t nlen = strlen(name);
    if (nlen == 0 || nlen > 32) return 0;
    uint64_t nameAddr = proc + off_proc_p_name;
    uint64_t qaddr = nameAddr & ~7ULL;
    size_t qoff = (size_t)(nameAddr & 7ULL);
    size_t matched = 0;
    bool terminated = false;
    for (int qi = 0; qi < 5 && matched <= nlen && !terminated; qi++) {
        uint64_t q = 0;
        if (!ds_kread64_checked(qaddr + (uint64_t)qi * 8ULL, &q)) return -1;
        const uint8_t *bytes = (const uint8_t *)&q;
        size_t start = (qi == 0) ? qoff : 0;
        for (size_t i = start; i < 8; i++) {
            uint8_t c = bytes[i];
            if (matched < nlen) {
                if (c != (uint8_t)name[matched]) return 0;
                matched++;
            } else {
                terminated = (c == 0);
                break;
            }
        }
    }
    return (matched == nlen && terminated) ? 1 : 0;
}

uint64_t procbyname(const char *name) {
    if (!name || strlen(name) == 0) {
        printf("(utils) invalid process name\n");
        return 0;
    }

    if (!ds_is_ready()) {
        printf("(utils) kernel R/W not ready\n");
        return 0;
    }

    uint64_t proc = 0;
    for (int t = 0; t < 3 && !is_kptr(proc); t++) {
        proc = allproc_head();
        if (!is_kptr(proc)) proc = kernproc_head();
        if (!is_kptr(proc)) usleep(50000);
    }
    if (!is_kptr(proc)) {
        utils_log_file("procbyname head unavailable name=%s", name);
        return 0;
    }

    for (int iter = 0; is_kptr(proc) && iter < 1024; iter++) {
        int match = -1;
        // ANE reads can fail transiently during model churn; retry the name
        // read a few times before moving on, like the libkrw proc walk.
        for (int t = 0; t < 3 && match < 0; t++) {
            match = proc_name_matches_fast(proc, name);
            if (match < 0) usleep(50000);
        }
        if (match == 1) return proc;
        uint64_t raw_next = 0;
        if (!kread64_retry(proc + off_proc_p_list_le_next, &raw_next, 3)) {
            utils_log_file("procbyname walk stop: next read failed iter=%d proc=0x%llx name=%s",
                           iter, proc, name);
            break;
        }
        int ok_next = 0;
        uint64_t next = list_next_ptr(raw_next, &ok_next);
        if (!ok_next || !is_kptr(next) || next == proc) {
            utils_log_file("procbyname walk stop: raw_next=0x%llx next=0x%llx ok=%d iter=%d proc=0x%llx",
                           raw_next, next, ok_next, iter, proc);
            break;
        }
        proc = next;
    }
    utils_log_file("procbyname failed: %s", name);
    return 0;
}

proc_entry_t* proclist(const char *search, int *out_count) {
    if (!ds_is_ready()) {
        *out_count = 0;
        return NULL;
    }

    bool list_all = (!search || strlen(search) == 0);

    uint64_t currentproc = allproc_head();
    if (!is_kptr(currentproc)) {
        currentproc = kernproc_head();
    }

    if (!is_kptr(currentproc)) {
        *out_count = 0;
        return NULL;
    }

    int capacity = 2048;
    proc_entry_t *results = malloc(sizeof(proc_entry_t) * capacity);
    if (!results) {
        *out_count = 0;
        return NULL;
    }

    int iter = 0;
    int matches = 0;

    while (currentproc && iter < 2000) {
        if (!is_kptr(currentproc)) break;

        char name[33] = {0};
        ds_kread(currentproc + proc_name_offset(), name, 32);
        name[32] = '\0';

        bool match = list_all || (strcasestr(name, search) != NULL);

        if (match) {
            if (matches >= capacity) break;

            results[matches].pid = ds_kread32(currentproc + PROC_PID_OFFSET);
            results[matches].uid = ds_kread32(currentproc + PROC_UID_OFFSET);
            results[matches].gid = ds_kread32(currentproc + PROC_GID_OFFSET);
            results[matches].kaddr = currentproc;
            strncpy(results[matches].name, name, sizeof(results[matches].name) - 1);
            results[matches].name[sizeof(results[matches].name) - 1] = '\0';

            matches++;
        }

        uint64_t raw_next = 0;
        if (!kread64_retry(currentproc + proc_next_offset(), &raw_next, 3)) break;
        int ok_next = 0;
        uint64_t next = list_next_ptr(raw_next, &ok_next);
        if (!ok_next || !is_kptr(next) || next == currentproc) break;

        currentproc = next;
        iter++;
    }

    *out_count = matches;
    return results;
}

void free_proclist(proc_entry_t *list) {
    if (list) free(list);
}

bool aslrstate;

void getaslrstate(void) {
    uint64_t launchd = procbypid(1);
    if (!launchd) {
        printf("(aslr) failed. could not find launchd proc\n");
        return;
    }

    uint32_t pflag = ds_kread32(launchd + PROC_PFLAG_OFFSET);
    aslrstate = !(pflag & P_DISABLE_ASLR);
    printf("(aslr) refreshed. aslr is %s\n", aslrstate ? "on" : "off");
}

int toggleaslr(void) {
    // libkrw port: launchd proc flag write not enabled (offsets unvalidated / risky).
    printf("(aslr) disabled in data-only libkrw port\n");
    return -1;
}

void hexdump(const void* data, size_t size) {
    char ascii[17];
    size_t i, j;
    ascii[16] = '\0';
    
    for (i = 0; i < size; ++i) {
        if ((i % 16) == 0) {
            printf("[0x%016llx+0x%03zx] ", &data, i);
        }

        printf("%02X ", ((unsigned char*)data)[i]);
        if (((unsigned char*)data)[i] >= ' ' && ((unsigned char*)data)[i] <= '~') {
            ascii[i % 16] = ((unsigned char*)data)[i];
        } else {
            ascii[i % 16] = '.';
        }

        if ((i + 1) % 8 == 0 || i + 1 == size) {
            printf(" ");
            if ((i + 1) % 16 == 0) {
                printf("|  %s \n", ascii);
            } else if (i + 1 == size) {
                ascii[(i + 1) % 16] = '\0';
                
                if ((i + 1) % 16 <= 8) {
                    printf(" ");
                } else {
                    for (j = (i + 1) % 16; j < 16; ++j) {
                        printf("   ");
                    }
                }

                printf("|  %s \n", ascii);
            }
        }
    }
}

void filehexdump(const char *path, size_t size) {
    int fd = open(path, O_RDONLY);
    void *buf = malloc(size);
    
    ssize_t n = read(fd, buf, size);
    close(fd);
    
    if (n > 0) {
        hexdump(buf, n);
    }
    
    free(buf);
}

uint64_t ipc_entry_lookup(uint64_t space, mach_port_name_t name) {
    uint64_t table = ds_kreadsmrptr(space + off_ipc_space_is_table);

    if (!is_pac_supported()) {
        table |= 0xFFFFFF8000000000ULL;
        table = ds_kallocarrdec(table);
    }

    return (table + (sizeof_ipc_entry * (name >> 8)));
}

uint64_t task_get_ipc_port_table_entry(uint64_t task, mach_port_t port) {
    uint64_t itk_space = ds_kreadptr(task + off_task_itk_space);
    return ipc_entry_lookup(itk_space, port);
}

uint64_t task_get_ipc_port_object(uint64_t task, mach_port_t port) {
    return ds_kreadptr(task_get_ipc_port_table_entry(task, port) + off_ipc_entry_ie_object);
}

uint64_t task_get_ipc_port_kobject(uint64_t task, mach_port_t port) {
    return ds_kreadptr(task_get_ipc_port_object(task, port) + off_ipc_port_ip_kobject);
}

uint64_t task_get_vm_map(uint64_t task_ptr) {
    return ds_kreadptr(task_ptr + off_task_map);
}

int disable_excguard_kill(uint64_t task) {
    uint32_t excGuard = ds_kread32(task + off_task_task_exc_guard);
    excGuard &= ~(TASK_EXC_GUARD_MP_CORPSE | TASK_EXC_GUARD_MP_FATAL);
    excGuard |= TASK_EXC_GUARD_MP_DELIVER;
    ds_kwrite32(task + off_task_task_exc_guard, excGuard);

    return 0;
}

uint64_t thread_get_t_tro(uint64_t thread) {
    return ds_kread64(thread + off_thread_t_tro);
}

uint64_t thread_get_task(uint64_t thread) {
    uint64_t tro = thread_get_t_tro(thread);
    return ds_kread64(tro + off_thread_ro_tro_task);
}

uint16_t thread_get_options(uint64_t thread) {
    return ds_kread16(thread + off_thread_options);
}

void thread_set_options(uint64_t thread, uint16_t options) {
    ds_kwrite16(thread + off_thread_options, options);
}

void thread_set_mutex(uint64_t thread, uint32_t ctid) {
    ds_kwrite32(thread + off_thread_mutex_lck_mtx_data, ctid);
}

uint32_t thread_get_mutex(uint64_t thread) {
    return ds_kread32(thread + off_thread_mutex_lck_mtx_data);
}

bool thread_get_kstackptr_checked(uint64_t thread, uint64_t *out) {
    uint64_t raw = 0;
    if (!ds_kread64_checked(thread + off_thread_machine_kstackptr, &raw)) {
        if (out) *out = 0;
        return false;
    }
    uint64_t v = retag_ptr(raw);
    if (out) *out = v;
    return true;
}

uint64_t thread_get_kstackptr(uint64_t thread) {
    uint64_t v = 0;
    (void)thread_get_kstackptr_checked(thread, &v);
    return v;
}

uint64_t thread_get_jop_pid(uint64_t thread) {
    return ds_kread64(thread + off_thread_machine_jop_pid);
}

uint64_t thread_get_rop_pid(uint64_t thread) {
    return ds_kread64(thread + off_thread_machine_rop_pid);
}

uint64_t proc_task(uint64_t proc) {
    return taskbyproc(proc);
}

uint64_t proc_find_by_name(const char* name) {
    return procbyname(name);
}

static uint64_t gSelfProc = 0;
static uint64_t gSelfTask = 0;

bool recover_proc_self(uint64_t proc) {
    printf("(utils) launchd proc: 0x%llx\n", proc);
    gSelfProc = proc;
    gSelfProc = procbypid(getpid());
    return gSelfProc != 0;
}

uint64_t proc_self(void) {
    if (!gSelfProc) {
        uint64_t p = ds_get_our_proc();
        if (p) gSelfProc = p;
        else gSelfProc = ourproc();
    }
    return gSelfProc;
}

uint64_t task_self(void) {
    if (!gSelfTask) {
        uint64_t t = ds_get_our_task();
        if (t) gSelfTask = t;
        else {
            uint64_t proc = proc_self();
            if (!proc) {
                return 0;
            }
            gSelfTask = proc_task(proc);
        }
    }
    return gSelfTask;
}

int crashproc(const char* name) {
    // libkrw port: thread saved-state write disabled.
    (void)name;
    printf("(crash) disabled in data-only libkrw port\n");
    return -1;
}
