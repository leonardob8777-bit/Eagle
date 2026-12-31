#include "LaraKRW_prefix.h"
//
//  offsets_profile.m
//  lara
//
//  Runtime/bundled offsets profile loader (JSON), signed remote profile cache,
//  and compiled 24A435 fallback.
//

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <limits.h>
#include "lk_offsets.h"
#include "offsets_profile.h"
#include "offsets_pubkey.h"

lara_carrier_offsets_t gCarrierOffsets;
lara_profile_extra_t gProfileExtra;
static bool gProfileReady = false;
static void lara_profile_reset_ptr_tag_mode(void);

// Implemented in RemoteProfileUpdater.swift via @_cdecl.
extern bool lara_swift_ed25519_verify(const uint8_t *pub, const uint8_t *msg, size_t msgLen,
                                      const uint8_t *sig, size_t sigLen);

typedef struct { const char *name; uint32_t *ptr; } lara_u32_field;
static const lara_u32_field gLaraOffsets[] = {
    { "off_arm_kernel_saved_state_sp", &off_arm_kernel_saved_state_sp },
    { "off_filedesc_fd_cdir", &off_filedesc_fd_cdir },
    { "off_filedesc_fd_ofiles", &off_filedesc_fd_ofiles },
    { "off_fileglob_fg_data", &off_fileglob_fg_data },
    { "off_fileglob_fg_flag", &off_fileglob_fg_flag },
    { "off_fileproc_fp_glob", &off_fileproc_fp_glob },
    { "off_ipc_entry_ie_object", &off_ipc_entry_ie_object },
    { "off_ipc_port_ip_kobject", &off_ipc_port_ip_kobject },
    { "off_ipc_space_is_table", &off_ipc_space_is_table },
    { "off_label_l_perpolicy_amfi", &off_label_l_perpolicy_amfi },
    { "off_label_l_perpolicy_sandbox", &off_label_l_perpolicy_sandbox },
    { "off_namecache_nc_child_tqe_next", &off_namecache_nc_child_tqe_next },
    { "off_namecache_nc_dvp", &off_namecache_nc_dvp },
    { "off_namecache_nc_name", &off_namecache_nc_name },
    { "off_namecache_nc_vp", &off_namecache_nc_vp },
    { "off_proc_p_fd", &off_proc_p_fd },
    { "off_proc_p_flag", &off_proc_p_flag },
    { "off_proc_p_list_le_next", &off_proc_p_list_le_next },
    { "off_proc_p_list_le_prev", &off_proc_p_list_le_prev },
    { "off_proc_p_name", &off_proc_p_name },
    { "off_proc_p_pid", &off_proc_p_pid },
    { "off_proc_p_proc_ro", &off_proc_p_proc_ro },
    { "off_proc_p_textvp", &off_proc_p_textvp },
    { "off_proc_ro_p_ucred", &off_proc_ro_p_ucred },
    { "off_proc_ro_pr_task", &off_proc_ro_pr_task },
    { "off_task_itk_space", &off_task_itk_space },
    { "off_task_map", &off_task_map },
    { "off_task_task_exc_guard", &off_task_task_exc_guard },
    { "off_task_threads_next", &off_task_threads_next },
    { "off_thread_ast", &off_thread_ast },
    { "off_thread_ctid", &off_thread_ctid },
    { "off_thread_guard_exc_info_code", &off_thread_guard_exc_info_code },
    { "off_thread_mach_exc_info_code", &off_thread_mach_exc_info_code },
    { "off_thread_mach_exc_info_exception_type", &off_thread_mach_exc_info_exception_type },
    { "off_thread_mach_exc_info_os_reason", &off_thread_mach_exc_info_os_reason },
    { "off_thread_machine_contextdata", &off_thread_machine_contextdata },
    { "off_thread_machine_jop_pid", &off_thread_machine_jop_pid },
    { "off_thread_machine_kstackptr", &off_thread_machine_kstackptr },
    { "off_thread_machine_rop_pid", &off_thread_machine_rop_pid },
    { "off_thread_machine_upcb", &off_thread_machine_upcb },
    { "off_thread_mutex_lck_mtx_data", &off_thread_mutex_lck_mtx_data },
    { "off_thread_options", &off_thread_options },
    { "off_thread_ro_tro_proc", &off_thread_ro_tro_proc },
    { "off_thread_ro_tro_task", &off_thread_ro_tro_task },
    { "off_thread_t_tro", &off_thread_t_tro },
    { "off_thread_task_threads_next", &off_thread_task_threads_next },
    { "off_ucred_cr_label", &off_ucred_cr_label },
    { "off_vm_map_entry_links_next", &off_vm_map_entry_links_next },
    { "off_vm_map_entry_vme_alias", &off_vm_map_entry_vme_alias },
    { "off_vm_map_entry_vme_object_or_delta", &off_vm_map_entry_vme_object_or_delta },
    { "off_vm_map_hdr", &off_vm_map_hdr },
    { "off_vm_map_header_links_next", &off_vm_map_header_links_next },
    { "off_vm_map_header_nentries", &off_vm_map_header_nentries },
    { "off_vm_named_entry_backing_copy", &off_vm_named_entry_backing_copy },
    { "off_vm_named_entry_size", &off_vm_named_entry_size },
    { "off_vm_object_ref_count", &off_vm_object_ref_count },
    { "off_vm_object_vo_un1_vou_size", &off_vm_object_vo_un1_vou_size },
    { "off_vnode_v_data", &off_vnode_v_data },
    { "off_vnode_v_flag", &off_vnode_v_flag },
    { "off_vnode_v_iocount", &off_vnode_v_iocount },
    { "off_vnode_v_mount", &off_vnode_v_mount },
    { "off_vnode_v_name", &off_vnode_v_name },
    { "off_vnode_v_ncchildren_tqh_first", &off_vnode_v_ncchildren_tqh_first },
    { "off_vnode_v_nclinks_lh_first", &off_vnode_v_nclinks_lh_first },
    { "off_vnode_v_parent", &off_vnode_v_parent },
    { "off_vnode_v_usecount", &off_vnode_v_usecount },
    { "off_vnode_v_writecount", &off_vnode_v_writecount },
    { "sizeof_ipc_entry", &sizeof_ipc_entry },
};

static char gCurMachine[64];
static char gCurBuild[32];
static char gCurKernelUUID[64];
static char gSelMachine[64];
static char gSelBuild[32];
static char gSelSource[32];

static void lara_err(char *err, size_t errsz, const char *msg) {
    if (err && errsz) {
        snprintf(err, errsz, "%s", msg ? msg : "error");
    }
}

static bool lara_dict_u32(NSDictionary *d, const char *key, uint32_t *out) {
    if (![d isKindOfClass:[NSDictionary class]]) return false;
    NSNumber *n = d[[NSString stringWithUTF8String:key]];
    if (![n isKindOfClass:[NSNumber class]]) return false;
    uint64_t v = n.unsignedLongLongValue;
    if (v > 0xffffffffULL) return false;
    if (out) *out = (uint32_t)v;
    return true;
}


static bool lara_dict_u64(NSDictionary *d, const char *key, uint64_t *out) {
    if (![d isKindOfClass:[NSDictionary class]]) return false;
    NSNumber *n = d[[NSString stringWithUTF8String:key]];
    if (![n isKindOfClass:[NSNumber class]]) return false;
    if (out) *out = n.unsignedLongLongValue;
    return true;
}

static bool lara_hex32(NSString *s, uint8_t out[32]) {
    if (![s isKindOfClass:[NSString class]] || s.length != 64) return false;
    const char *hs = s.UTF8String;
    for (int i = 0; i < 32; i++) {
        int hi = -1, lo = -1; char a = hs[i*2], b = hs[i*2+1];
        if (a >= '0' && a <= '9') hi = a - '0'; else if (a >= 'a' && a <= 'f') hi = a - 'a' + 10; else if (a >= 'A' && a <= 'F') hi = a - 'A' + 10;
        if (b >= '0' && b <= '9') lo = b - '0'; else if (b >= 'a' && b <= 'f') lo = b - 'a' + 10; else if (b >= 'A' && b <= 'F') lo = b - 'A' + 10;
        if (hi < 0 || lo < 0) return false;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return true;
}

static bool lara_parse_tbinding(NSDictionary *t, char *name, size_t nsz, uint64_t *size, uint8_t sha[32]) {
    if (![t isKindOfClass:[NSDictionary class]]) return false;
    id nm = t[@"name"], sz = t[@"size"], sh = t[@"sha256"];
    if (![nm isKindOfClass:[NSString class]] || !nm || ![sz isKindOfClass:[NSNumber class]]) return false;
    if (name && nsz) snprintf(name, nsz, "%s", [(NSString *)nm UTF8String]);
    if (size) *size = [sz unsignedLongLongValue];
    return lara_hex32((NSString *)sh, sha);
}

static void lara_sysctl_str(const char *name, char *out, size_t outsz) {
    memset(out, 0, outsz);
    size_t sz = outsz;
    if (sysctlbyname(name, out, &sz, NULL, 0) != 0) out[0] = 0;
}

const char *lara_profile_current_machine(void) {
    if (!gCurMachine[0]) lara_sysctl_str("hw.machine", gCurMachine, sizeof(gCurMachine));
    return gCurMachine;
}
const char *lara_profile_current_build(void) {
    if (!gCurBuild[0]) lara_sysctl_str("kern.osversion", gCurBuild, sizeof(gCurBuild));
    return gCurBuild;
}
const char *lara_profile_current_kernel_uuid(void) {
    if (!gCurKernelUUID[0]) lara_sysctl_str("kern.uuid", gCurKernelUUID, sizeof(gCurKernelUUID));
    return gCurKernelUUID;
}
const char *lara_profile_pubkey_fpr(void) { return LARA_PROFILE_PUBKEY_FPR; }
const char *lara_profile_selected_machine(void) { return gSelMachine; }
const char *lara_profile_selected_build(void) { return gSelBuild; }
const char *lara_profile_selected_source(void) { return gSelSource; }

const char *lara_profile_cache_dir(void) {
    static char dir[PATH_MAX];
    if (!dir[0]) {
        NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *base = paths.count ? paths[0] : NSTemporaryDirectory();
        NSString *d = [base stringByAppendingPathComponent:@"offsets_profiles"];
        [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
        strncpy(dir, d.UTF8String ?: "", sizeof(dir) - 1);
    }
    return dir;
}

const char *lara_profile_cached_path(const char *machine, const char *build) {
    static char path[PATH_MAX];
    if (!machine) machine = "";
    if (!build) build = "";
    NSString *name = [NSString stringWithFormat:@"%s-%s.signed.v4.json", machine, build];
    NSString *full = [[NSString stringWithUTF8String:lara_profile_cache_dir()]
                      stringByAppendingPathComponent:name];
    strncpy(path, full.UTF8String ?: "", sizeof(path) - 1);
    return path;
}

// ---------- canonical JSON + Ed25519 envelope verification ----------

static void lara_json_escape(NSMutableData *out, NSString *s) {
    [out appendBytes:"\"" length:1];
    NSData *u = [s dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *p = u.bytes;
    NSUInteger n = u.length;
    for (NSUInteger i = 0; i < n; i++) {
        uint8_t c = p[i];
        switch (c) {
            case '"': [out appendBytes:"\\\"" length:2]; break;
            case '\\': [out appendBytes:"\\\\" length:2]; break;
            case '\n': [out appendBytes:"\\n" length:2]; break;
            case '\r': [out appendBytes:"\\r" length:2]; break;
            case '\t': [out appendBytes:"\\t" length:2]; break;
            case '\b': [out appendBytes:"\\b" length:2]; break;
            case '\f': [out appendBytes:"\\f" length:2]; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    [out appendBytes:buf length:6];
                } else {
                    [out appendBytes:&c length:1];
                }
        }
    }
    [out appendBytes:"\"" length:1];
}

static bool lara_json_canonical(id obj, NSMutableData *out) {
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = obj;
        NSArray *keys = [[d allKeys] sortedArrayUsingSelector:@selector(compare:)];
        [out appendBytes:"{" length:1];
        for (NSUInteger i = 0; i < keys.count; i++) {
            id k = keys[i];
            if (![k isKindOfClass:[NSString class]]) return false;
            if (i) [out appendBytes:"," length:1];
            lara_json_escape(out, k);
            [out appendBytes:":" length:1];
            if (!lara_json_canonical(d[k], out)) return false;
        }
        [out appendBytes:"}" length:1];
        return true;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *a = obj;
        [out appendBytes:"[" length:1];
        for (NSUInteger i = 0; i < a.count; i++) {
            if (i) [out appendBytes:"," length:1];
            if (!lara_json_canonical(a[i], out)) return false;
        }
        [out appendBytes:"]" length:1];
        return true;
    }
    if ([obj isKindOfClass:[NSString class]]) {
        lara_json_escape(out, obj);
        return true;
    }
    if ([obj isKindOfClass:[NSNumber class]]) {
        NSNumber *n = obj;
        if (CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID()) {
            if (n.boolValue) [out appendBytes:"true" length:4];
            else [out appendBytes:"false" length:5];
            return true;
        }
        const char *t = n.objCType;
        char buf[64];
        if (t && (t[0] == 'Q' || t[0] == 'L' || t[0] == 'I' || t[0] == 'S' || t[0] == 'C')) {
            // Unsigned 64-bit values (e.g. extra_db_offsets kernel pointers > 2^63).
            snprintf(buf, sizeof(buf), "%llu", n.unsignedLongLongValue);
        } else if (t && (t[0] == 'q' || t[0] == 'l' || t[0] == 'i' || t[0] == 's')) {
            snprintf(buf, sizeof(buf), "%lld", n.longLongValue);
        } else {
            double dv = n.doubleValue;
            long long ll = n.longLongValue;
            if (dv == (double)ll) snprintf(buf, sizeof(buf), "%lld", ll);
            else snprintf(buf, sizeof(buf), "%.17g", dv);
        }
        [out appendBytes:buf length:strlen(buf)];
        return true;
    }
    if (obj == [NSNull null]) {
        [out appendBytes:"null" length:4];
        return true;
    }
    return false;
}

static NSData *lara_decode_signature(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return nil;
    NSData *d = [[NSData alloc] initWithBase64EncodedString:s options:0];
    if (d.length == 64) return d;
    if (s.length == 128) {
        NSMutableData *hex = [NSMutableData dataWithLength:64];
        uint8_t *p = hex.mutableBytes;
        const char *c = s.UTF8String;
        for (int i = 0; i < 64; i++) {
            unsigned int v = 0;
            if (sscanf(c + i * 2, "%2x", &v) != 1) return nil;
            p[i] = (uint8_t)v;
        }
        return hex;
    }
    return nil;
}

static bool lara_verify_ed25519(NSData *msg, NSData *sig) {
    if (!msg || sig.length != 64) return false;
    const uint8_t dummy = 0;
    const uint8_t *mb = msg.length ? (const uint8_t *)msg.bytes : &dummy;
    return lara_swift_ed25519_verify(gLaraProfilePubKey, mb, msg.length,
                                     (const uint8_t *)sig.bytes, sig.length);
}

static bool lara_kernel_uuid_matches(NSString *ku) {
    if (![ku isKindOfClass:[NSString class]] || ku.length == 0) return true;
    const char *cur = lara_profile_current_kernel_uuid();
    if (!cur || !cur[0]) return true;
    return [ku caseInsensitiveCompare:[NSString stringWithUTF8String:cur]] == NSOrderedSame;
}

// Validate + optionally apply an unsigned profile JSON object.
static bool lara_profile_validate_root(NSDictionary *root, const char *machine, const char *build,
                                       bool apply, char *err, size_t errsz) {
    if (![root isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "payload-not-object");
        return false;
    }
    NSString *pm = root[@"machine"];
    NSString *pb = root[@"build"];
    if (![pm isKindOfClass:[NSString class]] || ![pb isKindOfClass:[NSString class]]) {
        lara_err(err, errsz, "missing-identity");
        return false;
    }
    if (![pm isEqualToString:[NSString stringWithUTF8String:machine]] ||
        ![pb isEqualToString:[NSString stringWithUTF8String:build]]) {
        lara_err(err, errsz, "machine-build-mismatch");
        return false;
    }
    id schema = root[@"schema"];
    bool schema_ok = false;
    if ([schema isKindOfClass:[NSNumber class]]) {
        schema_ok = ([schema intValue] == 1);
    } else if ([schema isKindOfClass:[NSString class]]) {
        schema_ok = [schema isEqualToString:@"1"] ||
                    [schema isEqualToString:@"lara-offsets/v1"] ||
                    [schema isEqualToString:@"lara-profile/v1"];
    }
    if (!schema_ok) {
        lara_err(err, errsz, "schema-mismatch");
        return false;
    }
    NSDictionary *comp = root[@"completeness"];
    if (![comp isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "missing-completeness");
        return false;
    }
    NSNumber *covered = comp[@"covered"];
    NSNumber *total = comp[@"total"];
    if (![covered isKindOfClass:[NSNumber class]] || ![total isKindOfClass:[NSNumber class]]) {
        lara_err(err, errsz, "bad-completeness");
        return false;
    }
    if (covered.unsignedIntegerValue != total.unsignedIntegerValue ||
        total.unsignedIntegerValue < (unsigned long)(sizeof(gLaraOffsets) / sizeof(gLaraOffsets[0]))) {
        lara_err(err, errsz, "incomplete-profile");
        return false;
    }
    NSArray *missing = root[@"missing"];
    if (missing && (![missing isKindOfClass:[NSArray class]] || missing.count != 0)) {
        lara_err(err, errsz, "missing-offsets");
        return false;
    }
    NSDictionary *lo = root[@"lara_offsets"];
    NSDictionary *co = root[@"carrier_offsets"];
    if (![lo isKindOfClass:[NSDictionary class]] || ![co isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "missing-offset-maps");
        return false;
    }
    for (size_t i = 0; i < sizeof(gLaraOffsets) / sizeof(gLaraOffsets[0]); i++) {
        NSNumber *n = lo[[NSString stringWithUTF8String:gLaraOffsets[i].name]];
        if (![n isKindOfClass:[NSNumber class]]) {
            lara_err(err, errsz, "missing-lara-offset");
            return false;
        }
    }
    const char *req_carrier[] = {
        "proc_p_fd", "filedesc_fd_ofiles", "fileproc_fp_glob", "fileglob_fg_data",
        "socket_rcv_queue", "socket_rcv_tail", "socket_rcv_flags",
        "mbuf_m_data", "mbuf_m_ext_buf", "mbuf_m_ext_size", "mbuf_m_ext_refflags"
    };
    for (size_t i = 0; i < sizeof(req_carrier) / sizeof(req_carrier[0]); i++) {
        NSNumber *n = co[[NSString stringWithUTF8String:req_carrier[i]]];
        if (![n isKindOfClass:[NSNumber class]]) {
            lara_err(err, errsz, "missing-carrier-offset");
            return false;
        }
    }
    NSString *ku = root[@"kernel_uuid"];
    if (ku && ![ku isKindOfClass:[NSString class]]) {
        lara_err(err, errsz, "bad-kernel-uuid");
        return false;
    }
    if (ku && ![ku isEqualToString:@""] && !lara_kernel_uuid_matches(ku)) {
        lara_err(err, errsz, "kernel-uuid-mismatch");
        return false;
    }
    NSDictionary *ex = root[@"extra_db_offsets"];
    if (ex && ![ex isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "bad-extra-db-offsets");
        return false;
    }
    uint64_t ex_sb = 0, ex_te = 0, ex_is = 0;
    if ([ex isKindOfClass:[NSDictionary class]]) {
        NSNumber *n;
        if ((n = ex[@"static_kernel_base"]) && [n isKindOfClass:[NSNumber class]]) ex_sb = n.unsignedLongLongValue;
        if ((n = ex[@"text_exec_base"]) && [n isKindOfClass:[NSNumber class]]) ex_te = n.unsignedLongLongValue;
        if ((n = ex[@"image_size"]) && [n isKindOfClass:[NSNumber class]]) ex_is = n.unsignedLongLongValue;
        if (ex_sb) {
            bool wide = (ex_sb >= 0xfffffe0000000000ULL && ex_sb < 0xfffffe8000000000ULL);
            bool classic = (ex_sb >= 0xffffff8000000000ULL && ex_sb < 0xffffffff00000000ULL);
            if (!wide && !classic) { lara_err(err, errsz, "bad-static-kernel-base"); return false; }
            if (ex_te && ex_te <= ex_sb) { lara_err(err, errsz, "bad-text-exec-base"); return false; }
            if (ex_te && ex_is && ex_te >= ex_sb + ex_is) { lara_err(err, errsz, "text-exec-outside-image"); return false; }
        }
        id st = ex[@"ane_hwx_cpu_subtype"];
        if (!st) st = ex[@"hwx_cpusubtype"];
        if (st && (![st isKindOfClass:[NSNumber class]] || [st unsignedIntValue] == 0 ||
                   [st unsignedIntValue] > 0xffff)) {
            lara_err(err, errsz, "bad-hwx-cpu-subtype"); return false;
        }
    }
    {
        id st = root[@"ane_hwx_cpu_subtype"];
        if (st && (![st isKindOfClass:[NSNumber class]] || [st unsignedIntValue] == 0 ||
                   [st unsignedIntValue] > 0xffff)) {
            lara_err(err, errsz, "bad-hwx-cpu-subtype"); return false;
        }
    }
    // Optional signed per-build ANE template crafting block (CI schema).
    NSDictionary *at = root[@"ane_template"];
    if (!at && [ex isKindOfClass:[NSDictionary class]]) at = ex[@"ane_template"];
    if (at && ![at isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "bad-ane-template"); return false;
    }
    if ([at isKindOfClass:[NSDictionary class]]) {
        NSNumber *sc = at[@"schema"];
        NSString *kd = at[@"kind"];
        if (![sc isKindOfClass:[NSNumber class]] || sc.intValue != 1 ||
            ![kd isKindOfClass:[NSString class]] || ![kd isEqualToString:@"ane_f2_slot_map"]) {
            lara_err(err, errsz, "bad-ane-template-schema"); return false;
        }
        NSDictionary *store = at[@"store"], *slots = at[@"slots"], *read = at[@"read"];
        NSDictionary *benign = at[@"benign"], *write = at[@"write"];
        NSDictionary *po = at[@"patch_offsets"];
        NSDictionary *por = [po isKindOfClass:[NSDictionary class]] ? po[@"read"] : nil;
        NSDictionary *pow = [po isKindOfClass:[NSDictionary class]] ? po[@"write"] : nil;
        if (![store isKindOfClass:[NSDictionary class]] || ![slots isKindOfClass:[NSDictionary class]] ||
            ![read isKindOfClass:[NSDictionary class]] || ![benign isKindOfClass:[NSDictionary class]] ||
            ![write isKindOfClass:[NSDictionary class]] || ![por isKindOfClass:[NSDictionary class]] ||
            ![pow isKindOfClass:[NSDictionary class]]) {
            lara_err(err, errsz, "bad-ane-template-sections"); return false;
        }
        uint32_t v = 0;
        const char *slot_keys[] = {"x20_lo","x20_hi","x21_lo","x21_hi","x28_lo","x28_hi","x20_add","x28_add"};
        for (size_t i = 0; i < sizeof(slot_keys)/sizeof(slot_keys[0]); i++) {
            if (!lara_dict_u32(slots, slot_keys[i], &v) || v == 0 || v >= 0x20000000U) {
                lara_err(err, errsz, "bad-ane-template-slots"); return false;
            }
        }
        if (!lara_dict_u32(store, "offset", &v) || v == 0 || v > 0x10000U || (v & 7)) {
            lara_err(err, errsz, "bad-ane-template-store"); return false;
        }
        const char *read_keys[] = {"resource_offset","pointer_offset","final_offset","v_sub","delta20","delta28"};
        for (size_t i = 0; i < sizeof(read_keys)/sizeof(read_keys[0]); i++) {
            if (!lara_dict_u32(read, read_keys[i], &v)) {
                lara_err(err, errsz, "bad-ane-template-read"); return false;
            }
        }
        uint32_t res_off = 0, ptr_off = 0, d28 = 0, store_off = 0;
        lara_dict_u32(read, "resource_offset", &res_off);
        lara_dict_u32(read, "pointer_offset", &ptr_off);
        lara_dict_u32(read, "delta28", &d28);
        lara_dict_u32(store, "offset", &store_off);
        if (!res_off || res_off >= 0x1000U || !ptr_off || ptr_off >= 0x1000U ||
            d28 != ((res_off - store_off) & 0xffffffffU)) {
            lara_err(err, errsz, "bad-ane-template-delta28"); return false;
        }
        const char *benign_keys[] = {"v64_low","v64_high","delta20","delta28"};
        for (size_t i = 0; i < sizeof(benign_keys)/sizeof(benign_keys[0]); i++) {
            if (!lara_dict_u32(benign, benign_keys[i], &v)) {
                lara_err(err, errsz, "bad-ane-template-benign"); return false;
            }
        }
        const char *write_keys[] = {"delta28","delta20"};
        for (size_t i = 0; i < sizeof(write_keys)/sizeof(write_keys[0]); i++) {
            if (!lara_dict_u32(write, write_keys[i], &v)) {
                lara_err(err, errsz, "bad-ane-template-write"); return false;
            }
        }
        const char *pr_keys[] = {"p_x21_lo","p_x21_hi","p_x20_add","p_x28_add","v64_lo","v64_hi","delta20","delta28"};
        for (size_t i = 0; i < sizeof(pr_keys)/sizeof(pr_keys[0]); i++) {
            if (!lara_dict_u32(por, pr_keys[i], &v) || v == 0) {
                lara_err(err, errsz, "bad-ane-template-patch-read"); return false;
            }
        }
        const char *pw_keys[] = {"p_x20_lo","p_x20_hi","p_x21_lo","p_x21_hi","p_x28_add","p_x20_add",
                                 "x20_lo_value","x20_lo_zero","x20_hi_value","x20_hi_zero",
                                 "x21_lo_value","x21_lo_zero","x21_hi_value","x21_hi_zero",
                                 "x28_add_zero","x28_add_value","x20_add_zero","x20_add_zero2"};
        for (size_t i = 0; i < sizeof(pw_keys)/sizeof(pw_keys[0]); i++) {
            if (!lara_dict_u32(pow, pw_keys[i], &v) || v == 0) {
                lara_err(err, errsz, "bad-ane-template-patch-write"); return false;
            }
        }
    }
    // Signed va_layout block: kernel VA width/sign-extension/top-byte tag rules.
    NSDictionary *vl = root[@"va_layout"];
    if (![vl isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "missing-va-layout"); return false;
    }
    {
        NSNumber *sc = vl[@"schema"];
        NSString *kd = vl[@"kind"];
        NSString *band = vl[@"active_band"];
        NSNumber *bits = vl[@"bits"], *vmask = vl[@"va_mask"], *sbit = vl[@"sign_bit"];
        NSNumber *sext = vl[@"sign_extend_mask"], *tbt = vl[@"top_byte_tag"];
        NSNumber *tbits = vl[@"tag_bits"], *tmask = vl[@"tag_mask"], *tshift = vl[@"tag_shift"];
        NSNumber *ptag = vl[@"preserve_tag"], *ctop = vl[@"canonical_top_byte"];
        NSArray *ranges = vl[@"kernel_va_ranges"];
        if (![sc isKindOfClass:[NSNumber class]] || sc.intValue != 1 ||
            ![kd isKindOfClass:[NSString class]] || ![kd isEqualToString:@"kernel_va_layout"] ||
            ![band isKindOfClass:[NSString class]] ||
            ![bits isKindOfClass:[NSNumber class]] || ![vmask isKindOfClass:[NSNumber class]] ||
            ![sbit isKindOfClass:[NSNumber class]] || ![sext isKindOfClass:[NSNumber class]] ||
            ![tbt isKindOfClass:[NSNumber class]] || ![tbits isKindOfClass:[NSNumber class]] ||
            ![tmask isKindOfClass:[NSNumber class]] || ![tshift isKindOfClass:[NSNumber class]] ||
            ![ptag isKindOfClass:[NSNumber class]] || ![ctop isKindOfClass:[NSNumber class]] ||
            ![ranges isKindOfClass:[NSArray class]] || ranges.count < 1 || ranges.count > 4) {
            lara_err(err, errsz, "bad-va-layout-schema"); return false;
        }
        uint32_t vb = bits.unsignedIntValue;
        uint64_t vmask64 = vmask.unsignedLongLongValue, sbit64 = sbit.unsignedLongLongValue;
        uint64_t sext64 = sext.unsignedLongLongValue, tmask64 = tmask.unsignedLongLongValue;
        bool wide = (vb == 42);
        if ((vb != 39 && vb != 42) ||
            (wide ? ![band isEqualToString:@"wide"] : ![band isEqualToString:@"classic"]) ||
            vmask64 != ((1ULL << vb) - 1) || sbit64 != (1ULL << (vb - 1)) ||
            sext64 != ~vmask64 || tbits.unsignedIntValue != 8 ||
            tmask64 != 0xff00000000000000ULL || tshift.unsignedIntValue != 56 ||
            ctop.unsignedLongLongValue != 0xffULL ||
            (tbt.boolValue != wide) || (ptag.boolValue != wide)) {
            lara_err(err, errsz, "bad-va-layout-values"); return false;
        }
        if (ex_sb && ((ex_sb >= 0xfffffe0000000000ULL && ex_sb < 0xfffffe8000000000ULL) != wide)) {
            lara_err(err, errsz, "va-layout-base-mismatch"); return false;
        }
        for (id rr in ranges) {
            if (![rr isKindOfClass:[NSArray class]] || [(NSArray *)rr count] != 2 ||
                ![[(NSArray *)rr objectAtIndex:0] isKindOfClass:[NSNumber class]] ||
                ![[(NSArray *)rr objectAtIndex:1] isKindOfClass:[NSNumber class]]) {
                lara_err(err, errsz, "bad-va-layout-range"); return false;
            }
            uint64_t lo = [[(NSArray *)rr objectAtIndex:0] unsignedLongLongValue];
            uint64_t hi = [[(NSArray *)rr objectAtIndex:1] unsignedLongLongValue];
            if (lo >= hi) { lara_err(err, errsz, "bad-va-layout-range-values"); return false; }
        }
    }
    // Signed slide_leak block: per-OS decmpfs trigger availability/params.
    NSDictionary *slk = root[@"slide_leak"];
    if (![slk isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "missing-slide-leak"); return false;
    }
    {
        NSNumber *sc = slk[@"schema"];
        NSString *kd = slk[@"kind"];
        NSString *pref = slk[@"preferred"];
        NSDictionary *trig = slk[@"triggers"];
        NSDictionary *lz = [trig isKindOfClass:[NSDictionary class]] ? trig[@"lzfse_bvxn"] : nil;
        NSDictionary *rf = [trig isKindOfClass:[NSDictionary class]] ? trig[@"resourcefork"] : nil;
        if (![sc isKindOfClass:[NSNumber class]] || sc.intValue != 1 ||
            ![kd isKindOfClass:[NSString class]] || ![kd isEqualToString:@"kaslr_decmpfs_leak"] ||
            ![pref isKindOfClass:[NSString class]] ||
            (![pref isEqualToString:@"lzfse_bvxn"] &&
             ![pref isEqualToString:@"resourcefork"] &&
             ![pref isEqualToString:@"none"]) ||
            ![trig isKindOfClass:[NSDictionary class]] ||
            ![lz isKindOfClass:[NSDictionary class]] || ![rf isKindOfClass:[NSDictionary class]]) {
            lara_err(err, errsz, "bad-slide-leak-schema"); return false;
        }
        NSNumber *lza = lz[@"available"], *rfa = rf[@"available"];
        if (![lza isKindOfClass:[NSNumber class]] || ![rfa isKindOfClass:[NSNumber class]]) {
            lara_err(err, errsz, "bad-slide-leak-available"); return false;
        }
        if ([pref isEqualToString:@"lzfse_bvxn"] && !lza.boolValue) {
            lara_err(err, errsz, "slide-leak-preferred-unavailable"); return false;
        }
        if (lza.boolValue) {
            NSDictionary *pm = lz[@"params"];
            NSDictionary *scan = [pm isKindOfClass:[NSDictionary class]] ? pm[@"scan"] : nil;
            NSDictionary *groom = [pm isKindOfClass:[NSDictionary class]] ? pm[@"groom"] : nil;
            NSString *bm = [pm isKindOfClass:[NSDictionary class]] ? pm[@"block_magic"] : nil;
            if (![pm isKindOfClass:[NSDictionary class]] ||
                ![scan isKindOfClass:[NSDictionary class]] ||
                ![groom isKindOfClass:[NSDictionary class]] ||
                ![bm isKindOfClass:[NSString class]] || ![bm isEqualToString:@"bvxn"]) {
                lara_err(err, errsz, "bad-slide-leak-lzfse"); return false;
            }
            uint32_t v = 0;
            const char *pkeys[] = {"decmpfs_magic","decmpfs_type","uncompressed_size",
                                   "plain_len","cut","max_miss","kpage_off","pread_size"};
            for (size_t i = 0; i < sizeof(pkeys)/sizeof(pkeys[0]); i++) {
                if (!lara_dict_u32(pm, pkeys[i], &v)) {
                    lara_err(err, errsz, "bad-slide-leak-lzfse-params"); return false;
                }
            }
            if (!lara_dict_u32(scan, "frame_chain_min_links", &v) ||
                !lara_dict_u32(scan, "stack_page_size", &v)) {
                lara_err(err, errsz, "bad-slide-leak-lzfse-scan"); return false;
            }
            if (!lara_dict_u32(groom, "park_threads", &v) ||
                !lara_dict_u32(groom, "park_pool", &v) ||
                !lara_dict_u32(groom, "stack_size", &v) ||
                !lara_dict_u32(groom, "stack_collect_tick_s", &v)) {
                lara_err(err, errsz, "bad-slide-leak-lzfse-groom"); return false;
            }
        }
    }
    // Optional signed slide_pin block: validate when present (fail-closed if malformed).
    NSDictionary *sp = root[@"slide_pin"];
    if (sp && ![sp isKindOfClass:[NSDictionary class]]) { lara_err(err, errsz, "bad-slide-pin"); return false; }
    if ([sp isKindOfClass:[NSDictionary class]]) {
        NSNumber *schema = sp[@"schema"];
        NSString *kind = sp[@"kind"];
        NSDictionary *sl = sp[@"slide"];
        NSDictionary *vt = sp[@"vote"];
        NSArray *cands = sp[@"candidates"];
        if (![schema isKindOfClass:[NSNumber class]] || schema.intValue != 1 ||
            ![kind isKindOfClass:[NSString class]] || ![kind isEqualToString:@"kaslr_leak_lr_vote"] ||
            ![sl isKindOfClass:[NSDictionary class]] || ![vt isKindOfClass:[NSDictionary class]] ||
            ![cands isKindOfClass:[NSArray class]] || cands.count < 1 || cands.count > 16) {
            lara_err(err, errsz, "bad-slide-pin-schema"); return false;
        }
        NSNumber *smin = sl[@"min"], *smax = sl[@"max"], *sstep = sl[@"step"], *slowbits = sl[@"low_bits"], *slowmask = sl[@"low_mask"];
        NSNumber *mh = vt[@"min_hits"], *md = vt[@"min_distinct"], *mr = vt[@"min_ratio"];
        NSNumber *req = vt[@"require_all"];
        if (![smin isKindOfClass:[NSNumber class]] || ![smax isKindOfClass:[NSNumber class]] ||
            ![sstep isKindOfClass:[NSNumber class]] || ![slowbits isKindOfClass:[NSNumber class]] ||
            ![slowmask isKindOfClass:[NSNumber class]] || ![mh isKindOfClass:[NSNumber class]] ||
            ![md isKindOfClass:[NSNumber class]] || ![mr isKindOfClass:[NSNumber class]] ||
            ![req isKindOfClass:[NSNumber class]]) {
            lara_err(err, errsz, "bad-slide-pin-fields"); return false;
        }
        uint64_t smin64 = smin.unsignedLongLongValue, smax64 = smax.unsignedLongLongValue;
        uint64_t step64 = sstep.unsignedLongLongValue, lmask64 = slowmask.unsignedLongLongValue;
        uint32_t lbits = slowbits.unsignedIntValue;
        if (smin64 > smax64 || step64 == 0 || (step64 & (step64 - 1)) != 0 || lbits == 0 || lbits >= 64 ||
            lmask64 != ((1ULL << lbits) - 1) || mh.unsignedIntValue == 0 || md.unsignedIntValue == 0 ||
            mr.unsignedIntValue == 0) {
            lara_err(err, errsz, "bad-slide-pin-values"); return false;
        }
        for (id c in cands) {
            if (![c isKindOfClass:[NSDictionary class]]) { lara_err(err, errsz, "bad-slide-candidate"); return false; }
            NSDictionary *cd = c;
            NSNumber *va = cd[@"va"], *low = cd[@"low36"];
            if (![va isKindOfClass:[NSNumber class]] || ![low isKindOfClass:[NSNumber class]] ||
                (va.unsignedLongLongValue & lmask64) != low.unsignedLongLongValue) {
                lara_err(err, errsz, "bad-slide-candidate-values"); return false;
            }
        }
    }
    if (!apply) return true;

    memset(&gProfileExtra, 0, sizeof(gProfileExtra));
    lara_profile_reset_ptr_tag_mode();
    if ([ex isKindOfClass:[NSDictionary class]]) {
        #define EX_U64(field, key) do { NSNumber *n = ex[@key]; if ([n isKindOfClass:[NSNumber class]]) gProfileExtra.field = n.unsignedLongLongValue; } while (0)
        #define EX_U32(field, key) do { NSNumber *n = ex[@key]; if ([n isKindOfClass:[NSNumber class]]) gProfileExtra.field = (uint32_t)n.unsignedLongLongValue; } while (0)
        EX_U64(static_kernel_base, "static_kernel_base");
        EX_U64(text_exec_base, "text_exec_base");
        EX_U64(image_size, "image_size");
        EX_U64(allproc, "allproc");
        EX_U64(kernproc, "kernproc");
        EX_U64(rootvnode, "rootvnode");
        EX_U64(ane_helper, "ane_helper");
        EX_U64(ane_consumer, "ane_consumer");
        EX_U64(ane_immediate_caller, "ane_immediate_caller");
        EX_U64(host_stats_umull_site, "host_stats_umull_site");
        EX_U64(trace_ring_base, "trace_ring_base");
        EX_U64(trace_ring_counter, "trace_ring_counter");
        EX_U64(scratch_base, "scratch_base");
        EX_U64(scratch_size, "scratch_size");
        EX_U64(host_vm_info64_control_base, "host_vm_info64_control_base");
        EX_U64(host_vm_info64_data_base, "host_vm_info64_data_base");
        EX_U64(bulk_read_control_base, "bulk_read_control_base");
        EX_U64(bulk_read_data_base, "bulk_read_data_base");
        EX_U64(bulk_read_ack_control_base, "bulk_read_ack_control_base");
        EX_U64(bulk_read_ack_data_base, "bulk_read_ack_data_base");
        EX_U32(vm_map_pmap, "vm_map_pmap");
        EX_U32(proc_task_alloc, "proc_task_alloc");
        EX_U32(task_proc_ro, "task_proc_ro");
        EX_U32(task_size, "task_size");
        EX_U32(thread_machine_cpudatap, "thread_machine_CpuDatap");
        EX_U32(thread_id, "thread_id");
        EX_U32(thread_jop_flags, "thread_jop_flags");
        EX_U32(thread_cthread_self, "thread_cthread_self");
        EX_U32(thread_ro_tro_exc_actions, "thread_ro_tro_exc_actions");
        EX_U32(thread_mach_exc_info_subcode, "thread_mach_exc_info_subcode");
        EX_U32(ane_frame_size, "ane_frame_size");
        EX_U32(read_post_object_link_offset, "read_post_object_link_offset");
        EX_U32(read_sink_low_plane, "read_sink_low_plane");
        EX_U32(write_low_plane, "write_low_plane");
        EX_U32(exact_bind_vector_offset, "exact_bind_vector_offset");
        EX_U32(hwx_cpusubtype, "hwx_cpusubtype");
        {
            NSNumber *st = ex[@"ane_hwx_cpu_subtype"];
            if ([st isKindOfClass:[NSNumber class]]) gProfileExtra.hwx_cpusubtype = st.unsignedIntValue;
        }
        EX_U32(zero_map_count, "zero_map_count");
        EX_U64(capabilities, "capabilities");
        #undef EX_U64
        #undef EX_U32
    }
    {
        NSNumber *st = root[@"ane_hwx_cpu_subtype"];
        if ([st isKindOfClass:[NSNumber class]]) gProfileExtra.hwx_cpusubtype = st.unsignedIntValue;
    }
    {
        NSDictionary *at = root[@"ane_template"];
        if (!at && [ex isKindOfClass:[NSDictionary class]]) at = ex[@"ane_template"];
        if ([at isKindOfClass:[NSDictionary class]]) {
            NSDictionary *store = at[@"store"], *slots = at[@"slots"], *read = at[@"read"];
            NSDictionary *benign = at[@"benign"], *write = at[@"write"];
            NSDictionary *po = at[@"patch_offsets"];
            NSDictionary *por = po[@"read"], *pow = po[@"write"];
            lara_dict_u32(store, "offset", &gProfileExtra.at_store_offset);
            lara_dict_u32(slots, "x20_lo", &gProfileExtra.at_slots_x20_lo);
            lara_dict_u32(slots, "x20_hi", &gProfileExtra.at_slots_x20_hi);
            lara_dict_u32(slots, "x21_lo", &gProfileExtra.at_slots_x21_lo);
            lara_dict_u32(slots, "x21_hi", &gProfileExtra.at_slots_x21_hi);
            lara_dict_u32(slots, "x28_lo", &gProfileExtra.at_slots_x28_lo);
            lara_dict_u32(slots, "x28_hi", &gProfileExtra.at_slots_x28_hi);
            lara_dict_u32(slots, "x20_add", &gProfileExtra.at_slots_x20_add);
            lara_dict_u32(slots, "x28_add", &gProfileExtra.at_slots_x28_add);
            lara_dict_u32(read, "resource_offset", &gProfileExtra.at_read_resource_offset);
            lara_dict_u32(read, "pointer_offset", &gProfileExtra.at_read_pointer_offset);
            lara_dict_u32(read, "final_offset", &gProfileExtra.at_read_final_offset);
            lara_dict_u32(read, "v_sub", &gProfileExtra.at_read_v_sub);
            lara_dict_u32(read, "delta20", &gProfileExtra.at_read_delta20);
            lara_dict_u32(read, "delta28", &gProfileExtra.at_read_delta28);
            lara_dict_u32(read, "out_offset", &gProfileExtra.at_read_out_offset);
            if (!gProfileExtra.at_read_out_offset) gProfileExtra.at_read_out_offset = 0x80;
            lara_dict_u32(benign, "v64_low", &gProfileExtra.at_benign_v64_low);
            lara_dict_u32(benign, "v64_high", &gProfileExtra.at_benign_v64_high);
            lara_dict_u32(benign, "delta20", &gProfileExtra.at_benign_delta20);
            lara_dict_u32(benign, "delta28", &gProfileExtra.at_benign_delta28);
            lara_dict_u32(write, "delta28", &gProfileExtra.at_write_delta28);
            lara_dict_u32(write, "delta20", &gProfileExtra.at_write_delta20);
            lara_dict_u32(por, "p_x21_lo", &gProfileExtra.po_r_p_x21_lo);
            lara_dict_u32(por, "p_x21_hi", &gProfileExtra.po_r_p_x21_hi);
            lara_dict_u32(por, "p_x20_add", &gProfileExtra.po_r_p_x20_add);
            lara_dict_u32(por, "p_x28_add", &gProfileExtra.po_r_p_x28_add);
            lara_dict_u32(por, "v64_lo", &gProfileExtra.po_r_v64_lo);
            lara_dict_u32(por, "v64_hi", &gProfileExtra.po_r_v64_hi);
            lara_dict_u32(por, "delta20", &gProfileExtra.po_r_delta20);
            lara_dict_u32(por, "delta28", &gProfileExtra.po_r_delta28);
            lara_dict_u32(pow, "p_x20_lo", &gProfileExtra.po_w_p_x20_lo);
            lara_dict_u32(pow, "p_x20_hi", &gProfileExtra.po_w_p_x20_hi);
            lara_dict_u32(pow, "p_x21_lo", &gProfileExtra.po_w_p_x21_lo);
            lara_dict_u32(pow, "p_x21_hi", &gProfileExtra.po_w_p_x21_hi);
            lara_dict_u32(pow, "p_x28_add", &gProfileExtra.po_w_p_x28_add);
            lara_dict_u32(pow, "p_x20_add", &gProfileExtra.po_w_p_x20_add);
            lara_dict_u32(pow, "x20_lo_value", &gProfileExtra.po_w_x20_lo_value);
            lara_dict_u32(pow, "x20_lo_zero", &gProfileExtra.po_w_x20_lo_zero);
            lara_dict_u32(pow, "x20_hi_value", &gProfileExtra.po_w_x20_hi_value);
            lara_dict_u32(pow, "x20_hi_zero", &gProfileExtra.po_w_x20_hi_zero);
            lara_dict_u32(pow, "x21_lo_value", &gProfileExtra.po_w_x21_lo_value);
            lara_dict_u32(pow, "x21_lo_zero", &gProfileExtra.po_w_x21_lo_zero);
            lara_dict_u32(pow, "x21_hi_value", &gProfileExtra.po_w_x21_hi_value);
            lara_dict_u32(pow, "x21_hi_zero", &gProfileExtra.po_w_x21_hi_zero);
            lara_dict_u32(pow, "x28_add_zero", &gProfileExtra.po_w_x28_add_zero);
            lara_dict_u32(pow, "x28_add_value", &gProfileExtra.po_w_x28_add_value);
            lara_dict_u32(pow, "x20_add_zero", &gProfileExtra.po_w_x20_add_zero);
            lara_dict_u32(pow, "x20_add_zero2", &gProfileExtra.po_w_x20_add_zero2);
            {
                id tsz = at[@"template_size"] ?: at[@"size"];
                if ([tsz isKindOfClass:[NSNumber class]] && [tsz unsignedLongLongValue] > 0) {
                    gProfileExtra.ane_template_size = [tsz unsignedLongLongValue];
                }
                id th = at[@"sha256"] ?: at[@"template_sha256"];
                if ([th isKindOfClass:[NSString class]] && [(NSString *)th length] == 64) {
                    const char *hs = [(NSString *)th UTF8String];
                    int ok = 1;
                    for (int i = 0; i < 32; i++) {
                        int hi = -1, lo = -1;
                        char a = hs[i*2], b = hs[i*2+1];
                        if (a >= '0' && a <= '9') hi = a - '0'; else if (a >= 'a' && a <= 'f') hi = a - 'a' + 10; else if (a >= 'A' && a <= 'F') hi = a - 'A' + 10;
                        if (b >= '0' && b <= '9') lo = b - '0'; else if (b >= 'a' && b <= 'f') lo = b - 'a' + 10; else if (b >= 'A' && b <= 'F') lo = b - 'A' + 10;
                        if (hi < 0 || lo < 0) { ok = 0; break; }
                        gProfileExtra.ane_template_sha256[i] = (uint8_t)((hi << 4) | lo);
                    }
                    if (ok) gProfileExtra.ane_template_has_hash = true;
                }
            }
            gProfileExtra.ane_template_valid = true;
        }
    }
    // ---- Sealed Terminus-style blocks (templates/carrier/read_relay/bulk_read/remote_call) ----
    {
        NSDictionary *tp = root[@"templates"];
        if ([tp isKindOfClass:[NSDictionary class]]) {
            lara_hex32((NSString *)tp[@"catalog_sha256"], gProfileExtra.templates_catalog_sha);
            bool ok = lara_parse_tbinding(tp[@"read"], gProfileExtra.templates_read_name, sizeof(gProfileExtra.templates_read_name), &gProfileExtra.templates_read_size, gProfileExtra.templates_read_sha) &&
                      lara_parse_tbinding(tp[@"write"], gProfileExtra.templates_write_name, sizeof(gProfileExtra.templates_write_name), &gProfileExtra.templates_write_size, gProfileExtra.templates_write_sha) &&
                      lara_parse_tbinding(tp[@"exact_write"], gProfileExtra.templates_exact_name, sizeof(gProfileExtra.templates_exact_name), &gProfileExtra.templates_exact_size, gProfileExtra.templates_exact_sha) &&
                      lara_parse_tbinding(tp[@"zero"], gProfileExtra.templates_zero_name, sizeof(gProfileExtra.templates_zero_name), &gProfileExtra.templates_zero_size, gProfileExtra.templates_zero_sha);
            gProfileExtra.templates_valid = ok;
        }
        NSDictionary *cr = root[@"carrier"];
        if ([cr isKindOfClass:[NSDictionary class]]) {
            lara_dict_u32(cr, "read_sink_low_plane", &gProfileExtra.relay_read_low);
            lara_dict_u32(cr, "read_sink_high_plane", &gProfileExtra.relay_read_high);
            lara_dict_u32(cr, "write_low_plane", &gProfileExtra.relay_write_low);
            lara_dict_u32(cr, "write_high_plane", &gProfileExtra.relay_write_high);
            lara_dict_u32(cr, "read_post_object_link_offset", &gProfileExtra.relay_link_offset);
            lara_dict_u32(cr, "zero_map_count", &gProfileExtra.relay_zero_map);
            lara_dict_u32(cr, "exact_bind_vector_offset", &gProfileExtra.relay_exact_bind);
            id gen = cr[@"ane_generation"];
            if ([gen isKindOfClass:[NSString class]]) snprintf(gProfileExtra.carrier_ane_generation, sizeof(gProfileExtra.carrier_ane_generation), "%s", [(NSString *)gen UTF8String]);
            gProfileExtra.carrier_block_valid = true;
        }
        NSDictionary *rr = root[@"read_relay"];
        if ([rr isKindOfClass:[NSDictionary class]]) {
            lara_dict_u64(rr, "host_vm_info64_control_base", &gProfileExtra.relay_host_control);
            lara_dict_u64(rr, "host_vm_info64_data_base", &gProfileExtra.relay_host_data);
            lara_dict_u32(rr, "host_vm_info64_size", &gProfileExtra.relay_host_size);
            lara_dict_u32(rr, "read_sink_low_plane", &gProfileExtra.relay_read_low);
            lara_dict_u32(rr, "read_sink_high_plane", &gProfileExtra.relay_read_high);
            lara_dict_u32(rr, "write_low_plane", &gProfileExtra.relay_write_low);
            lara_dict_u32(rr, "write_high_plane", &gProfileExtra.relay_write_high);
            lara_dict_u32(rr, "read_post_object_link_offset", &gProfileExtra.relay_link_offset);
            lara_dict_u32(rr, "zero_map_count", &gProfileExtra.relay_zero_map);
            lara_dict_u32(rr, "exact_bind_vector_offset", &gProfileExtra.relay_exact_bind);
            id var = rr[@"host_stats_variant"];
            if ([var isKindOfClass:[NSString class]]) snprintf(gProfileExtra.relay_variant, sizeof(gProfileExtra.relay_variant), "%s", [(NSString *)var UTF8String]);
            gProfileExtra.read_relay_valid = true;
        }
        NSDictionary *br = root[@"bulk_read"];
        if ([br isKindOfClass:[NSDictionary class]]) {
            lara_dict_u64(br, "control_base", &gProfileExtra.bulk_control_base);
            lara_dict_u64(br, "data_base", &gProfileExtra.bulk_data_base);
            lara_dict_u64(br, "ack_control_base", &gProfileExtra.bulk_ack_control_base);
            lara_dict_u64(br, "ack_data_base", &gProfileExtra.bulk_ack_data_base);
            lara_dict_u32(br, "flavor", &gProfileExtra.bulk_flavor);
            lara_dict_u32(br, "count", &gProfileExtra.bulk_count);
            lara_dict_u32(br, "ack_flavor", &gProfileExtra.bulk_ack_flavor);
            lara_dict_u32(br, "ack_count", &gProfileExtra.bulk_ack_count);
            gProfileExtra.bulk_read_valid = true;
        }
        NSDictionary *rc = root[@"remote_call"];
        if ([rc isKindOfClass:[NSDictionary class]]) {
            bool ok = true;
            ok &= lara_dict_u32(rc, "thread_machine_flags", &gProfileExtra.rc_thread_machine_flags);
            ok &= lara_dict_u32(rc, "thread_options", &gProfileExtra.rc_thread_options);
            ok &= lara_dict_u32(rc, "thread_t_tro", &gProfileExtra.rc_thread_t_tro);
            ok &= lara_dict_u32(rc, "thread_ro_tro_proc", &gProfileExtra.rc_thread_ro_tro_proc);
            ok &= lara_dict_u32(rc, "thread_ro_tro_task", &gProfileExtra.rc_thread_ro_tro_task);
            ok &= lara_dict_u32(rc, "thread_ro_tro_exc_actions", &gProfileExtra.rc_thread_ro_tro_exc_actions);
            ok &= lara_dict_u32(rc, "thread_mach_exc_info_code", &gProfileExtra.rc_thread_mach_exc_info_code);
            ok &= lara_dict_u32(rc, "thread_mach_exc_info_subcode", &gProfileExtra.rc_thread_mach_exc_info_subcode);
            ok &= lara_dict_u32(rc, "thread_mach_exc_info_exception_type", &gProfileExtra.rc_thread_mach_exc_info_exception_type);
            ok &= lara_dict_u32(rc, "thread_mach_exc_info_os_reason", &gProfileExtra.rc_thread_mach_exc_info_os_reason);
            ok &= lara_dict_u32(rc, "thread_ast", &gProfileExtra.rc_thread_ast);
            ok &= lara_dict_u32(rc, "thread_ctid", &gProfileExtra.rc_thread_ctid);
            ok &= lara_dict_u32(rc, "thread_machine_CpuDatap", &gProfileExtra.rc_thread_machine_CpuDatap);
            ok &= lara_dict_u32(rc, "thread_machine_contextdata", &gProfileExtra.rc_thread_machine_contextdata);
            ok &= lara_dict_u32(rc, "thread_machine_kstackptr", &gProfileExtra.rc_thread_machine_kstackptr);
            ok &= lara_dict_u32(rc, "thread_machine_upcb", &gProfileExtra.rc_thread_machine_upcb);
            ok &= lara_dict_u32(rc, "thread_machine_jop_pid", &gProfileExtra.rc_thread_machine_jop_pid);
            ok &= lara_dict_u32(rc, "thread_machine_rop_pid", &gProfileExtra.rc_thread_machine_rop_pid);
            ok &= lara_dict_u32(rc, "thread_task_threads_next", &gProfileExtra.rc_thread_task_threads_next);
            ok &= lara_dict_u32(rc, "thread_task_threads_prev", &gProfileExtra.rc_thread_task_threads_prev);
            ok &= lara_dict_u32(rc, "thread_id", &gProfileExtra.rc_thread_id);
            ok &= lara_dict_u32(rc, "thread_cthread_self", &gProfileExtra.rc_thread_cthread_self);
            ok &= lara_dict_u32(rc, "thread_mutex_lck_mtx_s", &gProfileExtra.rc_thread_mutex_lck_mtx_s);
            ok &= lara_dict_u32(rc, "task_exc_guard", &gProfileExtra.rc_task_exc_guard);
            ok &= lara_dict_u32(rc, "task_itk_space", &gProfileExtra.rc_task_itk_space);
            ok &= lara_dict_u32(rc, "task_map", &gProfileExtra.rc_task_map);
            ok &= lara_dict_u32(rc, "task_proc_ro", &gProfileExtra.rc_task_proc_ro);
            ok &= lara_dict_u32(rc, "task_size", &gProfileExtra.rc_task_size);
            ok &= lara_dict_u32(rc, "proc_task_alloc", &gProfileExtra.rc_proc_task_alloc);
            ok &= lara_dict_u32(rc, "cpu_pending_ast", &gProfileExtra.rc_cpu_pending_ast);
            ok &= lara_dict_u32(rc, "vm_map_pmap", &gProfileExtra.rc_vm_map_pmap);
            gProfileExtra.remote_call_valid = ok;
        }
    }
    gProfileExtra.va_bits = (gProfileExtra.static_kernel_base >= 0xfffffe0000000000ULL &&
                             gProfileExtra.static_kernel_base < 0xfffffe8000000000ULL) ? 42 : 39;
    if ([vl isKindOfClass:[NSDictionary class]]) {
        gProfileExtra.va_bits = [vl[@"bits"] unsignedIntValue];
        gProfileExtra.va_mask = [vl[@"va_mask"] unsignedLongLongValue];
        gProfileExtra.va_sign_bit = [vl[@"sign_bit"] unsignedLongLongValue];
        gProfileExtra.va_sign_extend_mask = [vl[@"sign_extend_mask"] unsignedLongLongValue];
        gProfileExtra.va_top_byte_tag = [vl[@"top_byte_tag"] boolValue];
        gProfileExtra.va_tag_bits = [vl[@"tag_bits"] unsignedIntValue];
        gProfileExtra.va_tag_mask = [vl[@"tag_mask"] unsignedLongLongValue];
        gProfileExtra.va_tag_shift = [vl[@"tag_shift"] unsignedIntValue];
        gProfileExtra.va_preserve_tag = [vl[@"preserve_tag"] boolValue];
        gProfileExtra.va_canonical_top_byte = [vl[@"canonical_top_byte"] unsignedLongLongValue];
        NSArray *ranges = vl[@"kernel_va_ranges"];
        gProfileExtra.va_kernel_range_count = 0;
        for (NSUInteger i = 0; i < ranges.count && i < 4; i++) {
            NSArray *rr = ranges[i];
            gProfileExtra.va_kernel_lo[i] = [rr[0] unsignedLongLongValue];
            gProfileExtra.va_kernel_hi[i] = [rr[1] unsignedLongLongValue];
            gProfileExtra.va_kernel_range_count++;
        }
        gProfileExtra.va_layout_valid = true;
    }
    if ([slk isKindOfClass:[NSDictionary class]]) {
        NSString *pref = slk[@"preferred"];
        snprintf(gProfileExtra.slide_leak_preferred, sizeof(gProfileExtra.slide_leak_preferred),
                 "%s", pref.UTF8String ?: "none");
        NSDictionary *trig = slk[@"triggers"];
        NSDictionary *lz = trig[@"lzfse_bvxn"];
        NSDictionary *rf = trig[@"resourcefork"];
        gProfileExtra.slide_leak_lzfse_available = [lz[@"available"] boolValue];
        gProfileExtra.slide_leak_resourcefork_available = [rf[@"available"] boolValue];
        if (gProfileExtra.slide_leak_lzfse_available) {
            NSDictionary *pm = lz[@"params"], *scan = pm[@"scan"], *groom = pm[@"groom"];
            lara_dict_u32(pm, "decmpfs_magic", &gProfileExtra.sl_magic);
            lara_dict_u32(pm, "decmpfs_type", &gProfileExtra.sl_type);
            lara_dict_u32(pm, "uncompressed_size", &gProfileExtra.sl_uncompressed_size);
            lara_dict_u32(pm, "plain_len", &gProfileExtra.sl_plain_len);
            lara_dict_u32(pm, "cut", &gProfileExtra.sl_cut);
            lara_dict_u32(pm, "max_miss", &gProfileExtra.sl_max_miss);
            lara_dict_u32(pm, "kpage_off", &gProfileExtra.sl_kpage_off);
            lara_dict_u32(pm, "pread_size", &gProfileExtra.sl_pread_size);
            gProfileExtra.sl_msync_invalidate = [pm[@"msync_invalidate"] boolValue] ? 1 : 0;
            lara_dict_u32(scan, "frame_chain_min_links", &gProfileExtra.sl_scan_min_links);
            lara_dict_u32(scan, "stack_page_size", &gProfileExtra.sl_scan_stack_page_size);
            gProfileExtra.sl_dedupe = [scan[@"dedupe_distinct_words"] boolValue] ? 1 : 0;
            lara_dict_u32(groom, "park_threads", &gProfileExtra.sl_groom_park_threads);
            lara_dict_u32(groom, "park_pool", &gProfileExtra.sl_groom_park_pool);
            lara_dict_u32(groom, "stack_size", &gProfileExtra.sl_groom_stack_size);
            gProfileExtra.sl_groom_squeeze_chunk = [groom[@"squeeze_chunk"] unsignedLongLongValue];
            gProfileExtra.sl_groom_squeeze_margin = [groom[@"squeeze_margin"] unsignedLongLongValue];
            lara_dict_u32(groom, "stack_collect_tick_s", &gProfileExtra.sl_groom_stack_collect_tick);
        }
        gProfileExtra.slide_leak_valid = true;
    }
    if ([sp isKindOfClass:[NSDictionary class]]) {
        NSDictionary *sl = sp[@"slide"];
        NSDictionary *vt = sp[@"vote"];
        NSArray *cands = sp[@"candidates"];
        gProfileExtra.slide_min = [sl[@"min"] unsignedLongLongValue];
        gProfileExtra.slide_max = [sl[@"max"] unsignedLongLongValue];
        gProfileExtra.slide_step = [sl[@"step"] unsignedLongLongValue];
        gProfileExtra.slide_low_bits = [sl[@"low_bits"] unsignedIntValue];
        gProfileExtra.slide_low_mask = [sl[@"low_mask"] unsignedLongLongValue];
        gProfileExtra.slide_min_hits = [vt[@"min_hits"] unsignedIntValue];
        gProfileExtra.slide_min_distinct = [vt[@"min_distinct"] unsignedIntValue];
        gProfileExtra.slide_min_ratio = [vt[@"min_ratio"] unsignedIntValue];
        gProfileExtra.slide_require_all = [vt[@"require_all"] boolValue];
        gProfileExtra.slide_candidate_count = (uint32_t)cands.count;
        for (NSUInteger i = 0; i < cands.count && i < 16; i++) {
            NSDictionary *cd = cands[i];
            gProfileExtra.slide_candidates_low36[i] = [cd[@"low36"] unsignedLongLongValue];
            gProfileExtra.slide_candidates_va[i] = [cd[@"va"] unsignedLongLongValue];
        }
        gProfileExtra.slide_pin_valid = true;
    }

    for (size_t i = 0; i < sizeof(gLaraOffsets) / sizeof(gLaraOffsets[0]); i++) {
        NSNumber *n = lo[[NSString stringWithUTF8String:gLaraOffsets[i].name]];
        *gLaraOffsets[i].ptr = (uint32_t)n.unsignedLongLongValue;
    }
    #define CAR_U32(field, key) do { NSNumber *n = co[@key]; if ([n isKindOfClass:[NSNumber class]]) gCarrierOffsets.field = (uint32_t)n.unsignedLongLongValue; } while (0)
    #define CAR_U64(field, key) do { NSNumber *n = co[@key]; if ([n isKindOfClass:[NSNumber class]]) gCarrierOffsets.field = (uint64_t)n.unsignedLongLongValue; } while (0)
    CAR_U32(proc_p_fd, "proc_p_fd");
    CAR_U32(filedesc_fd_ofiles, "filedesc_fd_ofiles");
    CAR_U32(fileproc_fp_glob, "fileproc_fp_glob");
    CAR_U32(fileglob_fg_data, "fileglob_fg_data");
    CAR_U32(socket_rcv_queue, "socket_rcv_queue");
    CAR_U32(socket_rcv_tail, "socket_rcv_tail");
    CAR_U32(socket_rcv_flags, "socket_rcv_flags");
    CAR_U32(socket_sb_cc, "socket_sb_cc");
    CAR_U32(socket_sb_hiwat, "socket_sb_hiwat");
    CAR_U32(socket_sb_mbcnt, "socket_sb_mbcnt");
    CAR_U32(socket_sb_mbmax, "socket_sb_mbmax");
    CAR_U32(socket_sb_ctl, "socket_sb_ctl");
    CAR_U32(socket_sb_lowat, "socket_sb_lowat");
    CAR_U32(socket_sb_mb, "socket_sb_mb");
    CAR_U32(socket_sb_mbtail, "socket_sb_mbtail");
    CAR_U32(socket_sb_lastrecord, "socket_sb_lastrecord");
    CAR_U32(socket_sb_idealsize, "socket_sb_idealsize");
    CAR_U32(socket_sb_flags, "socket_sb_flags");
    CAR_U32(mbuf_m_next, "mbuf_m_next");
    CAR_U32(mbuf_m_nextpkt, "mbuf_m_nextpkt");
    CAR_U32(mbuf_m_data, "mbuf_m_data");
    CAR_U32(mbuf_m_len, "mbuf_m_len");
    CAR_U32(mbuf_m_type, "mbuf_m_type");
    CAR_U32(mbuf_m_flags, "mbuf_m_flags");
    CAR_U32(mbuf_m_ext_buf, "mbuf_m_ext_buf");
    CAR_U32(mbuf_m_ext_free, "mbuf_m_ext_free");
    CAR_U32(mbuf_m_ext_size, "mbuf_m_ext_size");
    CAR_U32(mbuf_m_ext_arg, "mbuf_m_ext_arg");
    CAR_U32(mbuf_m_ext_refflags, "mbuf_m_ext_refflags");
    CAR_U32(pmap_root_tte, "pmap_root_tte");
    CAR_U32(pmap_root_ttep, "pmap_root_ttep");
    CAR_U64(ptov_enabled, "ptov_enabled");
    CAR_U64(ptov_count_pointer, "ptov_count_pointer");
    CAR_U64(ptov_table_pointer, "ptov_table_pointer");
    CAR_U64(socket_debug, "socket_debug");
    CAR_U64(socket_pid_hash_descriptor, "socket_pid_hash_descriptor");
    #undef CAR_U32
    #undef CAR_U64
    return true;
}

bool lara_profile_validate_payload_bytes(const uint8_t *bytes, size_t len,
                                         const char *machine, const char *build,
                                         bool apply, char *err, size_t errsz) {
    if (!bytes || !len || !machine || !build) {
        lara_err(err, errsz, "empty-payload");
        return false;
    }
    NSData *data = [NSData dataWithBytes:bytes length:len];
    NSError *e = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&e];
    if (![root isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "payload-not-json");
        return false;
    }
    return lara_profile_validate_root(root, machine, build, apply, err, errsz);
}

static bool lara_sha256_hex_matches(NSData *data, NSString *expected) {
    if (![expected isKindOfClass:[NSString class]] || expected.length != 64) return false;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    char hex[65];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        snprintf(hex + i * 2, 3, "%02x", digest[i]);
    }
    return strncasecmp(hex, expected.UTF8String, 64) == 0;
}

bool lara_profile_verify_signed_bytes(const uint8_t *bytes, size_t len,
                                      const char *machine, const char *build,
                                      bool apply, char *err, size_t errsz) {
    if (!bytes || !len || !machine || !build) {
        lara_err(err, errsz, "empty-envelope");
        return false;
    }
    NSData *data = [NSData dataWithBytes:bytes length:len];
    NSError *e = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&e];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        lara_err(err, errsz, "envelope-not-json");
        return false;
    }
    NSDictionary *env = obj;
    // Envelope identity must match the requested machine+build.
    NSString *em = env[@"machine"];
    NSString *eb = env[@"build"];
    if (em && (![em isKindOfClass:[NSString class]] ||
               ![em isEqualToString:[NSString stringWithUTF8String:machine]])) {
        lara_err(err, errsz, "envelope-machine-mismatch");
        return false;
    }
    if (eb && (![eb isKindOfClass:[NSString class]] ||
               ![eb isEqualToString:[NSString stringWithUTF8String:build]])) {
        lara_err(err, errsz, "envelope-build-mismatch");
        return false;
    }
    id envSchema = env[@"schema"];
    if (envSchema && (![envSchema isKindOfClass:[NSNumber class]] || [envSchema intValue] != 1)) {
        lara_err(err, errsz, "envelope-schema-mismatch");
        return false;
    }

    NSData *payload = nil;
    if ([env[@"profile"] isKindOfClass:[NSDictionary class]]) {
        // ios-offsets-db signed envelope (scripts/signing.py):
        // sha256/signature_ed25519 over canonical-json(profile).
        NSMutableData *canon = [NSMutableData data];
        if (!lara_json_canonical(env[@"profile"], canon)) {
            lara_err(err, errsz, "canonical-failed");
            return false;
        }
        if (!lara_sha256_hex_matches(canon, env[@"sha256"])) {
            lara_err(err, errsz, "sha256-mismatch");
            return false;
        }
        NSString *sigStr = env[@"signature_ed25519"];
        if (![sigStr isKindOfClass:[NSString class]]) sigStr = env[@"signature"];
        NSData *sig = lara_decode_signature(sigStr);
        if (!sig) {
            lara_err(err, errsz, "bad-signature-encoding");
            return false;
        }
        if (!lara_verify_ed25519(canon, sig)) {
            lara_err(err, errsz, "bad-signature");
            return false;
        }
        payload = canon;
    } else {
        NSString *sigStr = env[@"signature"];
        NSData *sig = lara_decode_signature(sigStr);
        if (!sig) {
            lara_err(err, errsz, "bad-signature-encoding");
            return false;
        }
        NSString *payloadB64 = env[@"payload_b64"];
        if ([payloadB64 isKindOfClass:[NSString class]]) {
            payload = [[NSData alloc] initWithBase64EncodedString:payloadB64 options:0];
            if (!payload.length) {
                lara_err(err, errsz, "bad-payload-b64");
                return false;
            }
            if (!lara_verify_ed25519(payload, sig)) {
                lara_err(err, errsz, "bad-signature");
                return false;
            }
        } else if ([env[@"payload"] isKindOfClass:[NSDictionary class]]) {
            NSMutableData *canon = [NSMutableData data];
            if (!lara_json_canonical(env[@"payload"], canon)) {
                lara_err(err, errsz, "canonical-failed");
                return false;
            }
            if (!lara_verify_ed25519(canon, sig)) {
                lara_err(err, errsz, "bad-signature");
                return false;
            }
            payload = canon;
        } else {
            NSMutableDictionary *flat = [env mutableCopy];
            [flat removeObjectForKey:@"signature"];
            NSMutableData *canon = [NSMutableData data];
            if (!lara_json_canonical(flat, canon)) {
                lara_err(err, errsz, "canonical-failed");
                return false;
            }
            if (!lara_verify_ed25519(canon, sig)) {
                lara_err(err, errsz, "bad-signature");
                return false;
            }
            payload = canon;
        }
    }
    // Envelope kernel_uuid (when present) must match the signed payload's
    // kernel_uuid and, when readable on this device, the device kernel UUID.
    NSString *eku = env[@"kernel_uuid"];
    if (eku && ![eku isKindOfClass:[NSString class]]) {
        lara_err(err, errsz, "bad-envelope-kernel-uuid");
        return false;
    }
    id profObj = env[@"profile"];
    if ([profObj isKindOfClass:[NSDictionary class]]) {
        NSString *pku = ((NSDictionary *)profObj)[@"kernel_uuid"];
        if (eku && eku.length && [pku isKindOfClass:[NSString class]] && pku.length &&
            [eku caseInsensitiveCompare:pku] != NSOrderedSame) {
            lara_err(err, errsz, "kernel-uuid-mismatch");
            return false;
        }
    }
    if (eku && eku.length && !lara_kernel_uuid_matches(eku)) {
        lara_err(err, errsz, "kernel-uuid-mismatch");
        return false;
    }
    return lara_profile_validate_payload_bytes((const uint8_t *)payload.bytes, payload.length,
                                               machine, build, apply, err, errsz);
}

bool lara_profile_load_cached_signed(const char *machine, const char *build,
                                     bool apply, char *err, size_t errsz) {
    const char *path = lara_profile_cached_path(machine, build);
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
    if (!data.length) {
        lara_err(err, errsz, "no-cache");
        return false;
    }
    return lara_profile_verify_signed_bytes((const uint8_t *)data.bytes, data.length,
                                            machine, build, apply, err, errsz);
}

bool lara_profile_supported(const char *machine, const char *build) {
    if (!machine || !build || !machine[0] || !build[0]) return false;
    char err[96];
    return lara_profile_load_cached_signed(machine, build, false, err, sizeof(err));
}

uint32_t lara_profile_va_bits(void) {
    return gProfileExtra.va_bits ? gProfileExtra.va_bits : 39;
}

bool lara_profile_is_wide_va(void) {
    if (gProfileExtra.va_layout_valid) return gProfileExtra.va_preserve_tag;
    return lara_profile_va_bits() >= 42;
}

uint64_t lara_profile_normalize_ptr(uint64_t raw) {
    if (!raw) return 0;
    uint32_t bits = lara_profile_va_bits();
    uint64_t mask, sign, ext;
    if (gProfileExtra.va_layout_valid) {
        mask = gProfileExtra.va_mask;
        sign = gProfileExtra.va_sign_bit;
        ext = gProfileExtra.va_sign_extend_mask;
    } else {
        if (bits < 32 || bits >= 64) return raw;
        mask = (1ULL << bits) - 1;
        sign = 1ULL << (bits - 1);
        ext = ~mask;
    }
    uint64_t v = raw & mask;
    if (v & sign) v |= ext;
    return v;
}

// On iOS 27 wide-VA (42-bit) kernels the logical MTE pointer form is
// 0xfT<canonical address>: bits 63:60 are fixed 0xf, bits 59:56 carry the
// 4-bit MTE tag, and bits 55:42 are the canonical sign extension. Raw
// pointers read from kernel memory may still carry PAC/sign bits in the
// high nibble (e.g. 0xdd.../0x39.../0x36...), so checks canonicalize bits
// 63:60 while access pointers preserve the real low-nibble tag bits 59:56.
static bool lara_profile_is_canonical_kernel(uint64_t c) {
    return c &&
           (c & 0xffff000000000000ULL) == 0xffff000000000000ULL &&
           c != 0xffffffffffffffffULL;
}

static int gWidePtrTagMode = 0;      // 0 unknown, 1 tags active, 2 no-tag kernel
static int gWidePlainTagFCount = 0;

static void lara_profile_reset_ptr_tag_mode(void) {
    gWidePtrTagMode = 0;
    gWidePlainTagFCount = 0;
}

// Observe a pointer read from kernel memory to decide whether this kernel
// actually carries top-byte MTE tags.  Plain kernel pointers on a tagged
// kernel have bits 63:60 == 0xf and a tag in bits 59:56; on a kernel without
// TBI/tags every plain pointer is canonical 0xfffffe... (tag nibble 0xf).
// Once enough plain pointers all carry 0xf, treat the kernel as untagged so
// PAC-signed fields are stripped to canonical form instead of keeping a
// signature nibble as if it were an MTE tag.
void lara_profile_note_raw_ptr(uint64_t raw) {
    if (!raw || !lara_profile_is_wide_va()) return;
    if (gWidePtrTagMode != 0) return;
    uint64_t canon = lara_profile_normalize_ptr(raw);
    if (!lara_profile_is_canonical_kernel(canon)) return;
    const uint64_t logical_tag_mask = 0x0f00000000000000ULL;
    bool logical = ((raw | logical_tag_mask) == canon);
    if (!logical) return;
    uint64_t tag = (raw >> 56) & 0x0fULL;
    if (tag != 0x0fULL) {
        gWidePtrTagMode = 1;
        printf("(offs) wide-VA pointer tags active (tag=0x%llx)\n",
               (unsigned long long)tag);
        fflush(stdout);
        return;
    }
    if (++gWidePlainTagFCount >= 4) {
        gWidePtrTagMode = 2;
        printf("(offs) wide-VA pointer tags inactive; canonicalizing PAC pointers\n");
        fflush(stdout);
    }
}

static uint64_t lara_profile_wide_logical(uint64_t raw, uint64_t canon) {
    if (!lara_profile_is_wide_va() || !lara_profile_is_canonical_kernel(canon))
        return canon;
    const uint64_t logical_tag_mask = 0x0f00000000000000ULL;
    if (gWidePtrTagMode == 2) {
        // Kernel has no top-byte tags/TBI: strip PAC/sign bits completely.
        return canon;
    }
    uint64_t tag = (raw >> 56) & 0x0fULL;
    return (canon & ~logical_tag_mask) | (tag << 56);
}

uint64_t lara_profile_preserve_ptr(uint64_t raw) {
    if (!raw) return 0;
    uint64_t canon = lara_profile_normalize_ptr(raw);
    return lara_profile_wide_logical(raw, canon);
}

uint64_t lara_profile_preserve_tag(uint64_t raw, uint64_t resolved) {
    uint64_t canon = lara_profile_normalize_ptr(resolved);
    return lara_profile_wide_logical(raw, canon);
}

bool lara_profile_is_kptr(uint64_t raw) {
    if (!raw) return false;
    uint64_t c = lara_profile_normalize_ptr(raw);
    return lara_profile_is_canonical_kernel(c);
}

bool lara_profile_is_logical_kptr(uint64_t raw) {
    if (!raw) return false;
    uint64_t c = lara_profile_normalize_ptr(raw);
    if (!lara_profile_is_canonical_kernel(c)) return false;
    if (!lara_profile_is_wide_va()) return true;
    if (((raw >> 60) & 0x0fULL) != 0x0fULL) return false;
    const uint64_t logical_tag_mask = 0x0f00000000000000ULL;
    return (raw & ~logical_tag_mask) == (c & ~logical_tag_mask);
}

bool lara_profile_is_kernel_va(uint64_t raw) {
    if (!lara_profile_is_kptr(raw)) return false;
    uint64_t c = lara_profile_normalize_ptr(raw);
    if (gProfileExtra.va_layout_valid && gProfileExtra.va_kernel_range_count > 0) {
        for (uint32_t i = 0; i < gProfileExtra.va_kernel_range_count; i++) {
            if (c >= gProfileExtra.va_kernel_lo[i] && c < gProfileExtra.va_kernel_hi[i])
                return true;
        }
        return false;
    }
    return (c >= 0xffffff8000000000ULL && c < 0xffffffff00000000ULL) ||
           (c >= 0xfffffe0000000000ULL && c < 0xfffffe8000000000ULL);
}

bool lara_profile_ready(void) { return gProfileReady; }

const char *lara_profile_invariants_error(void) {
    return gProfileExtra.invariants_error[0] ? gProfileExtra.invariants_error : NULL;
}

static bool lara_profile_validate_structural_invariants(void) {
    gProfileExtra.invariants_checked = true;
    gProfileExtra.invariants_error[0] = 0;
    // Legacy cached profiles without sealed blocks remain accepted (backward compat).
    if (!gProfileExtra.templates_valid && !gProfileExtra.read_relay_valid &&
        !gProfileExtra.bulk_read_valid && !gProfileExtra.remote_call_valid) return true;
    #define INV_FAIL(msg) do { snprintf(gProfileExtra.invariants_error, sizeof(gProfileExtra.invariants_error), "%s", msg); return false; } while (0)
    if (gProfileExtra.templates_valid) {
        if (gProfileExtra.templates_read_size != 65536 || gProfileExtra.templates_write_size != 81920 ||
            gProfileExtra.templates_exact_size != 81920 ||
            (gProfileExtra.templates_zero_size != 65536 && gProfileExtra.templates_zero_size != 81920)) {
            INV_FAIL("template-size-invariant");
        }
        uint8_t z[32] = {0};
        if (memcmp(gProfileExtra.templates_catalog_sha, z, 32) == 0) INV_FAIL("template-catalog-sha-empty");
    }
    if (gProfileExtra.read_relay_valid) {
        if (gProfileExtra.relay_host_size != 0x1a0) INV_FAIL("host-vm-info64-size");
        if (gProfileExtra.relay_read_high != gProfileExtra.relay_read_low + 1 ||
            gProfileExtra.relay_write_high != gProfileExtra.relay_write_low + 1) INV_FAIL("ane-sink-planes-not-consecutive");
        uint32_t link = gProfileExtra.relay_link_offset, rl = gProfileExtra.relay_read_low, wl = gProfileExtra.relay_write_low;
        bool legacy = (link == 0 && rl == 235 && wl == 91);
        bool redirect = (link >= 0x2600 && link <= 0x2738 && (link & 7) == 0 && rl == 237 && wl == 93);
        bool betaHybrid = (link == 0x2700 && rl == 235 && wl == 93);
        bool fixed273 = (link == 0 && rl == 237 && wl == 93);
        if (!legacy && !redirect && !betaHybrid && !fixed273) INV_FAIL("ane-geometry-class");
    }
    if (gProfileExtra.bulk_read_valid) {
        if (gProfileExtra.relay_host_control) {
            if (gProfileExtra.bulk_ack_control_base != gProfileExtra.relay_host_control + 0x28) INV_FAIL("bulk-ack-control-offset");
            if (gProfileExtra.bulk_control_base != gProfileExtra.relay_host_control + 0xf0) INV_FAIL("bulk-control-offset");
        }
        if (gProfileExtra.bulk_flavor != 3 || gProfileExtra.bulk_count != 4 ||
            gProfileExtra.bulk_ack_flavor != 5 || gProfileExtra.bulk_ack_count != 12) INV_FAIL("bulk-flavor-count");
    }
    if (gProfileExtra.remote_call_valid) {
        uint32_t rcvals[] = { gProfileExtra.rc_thread_machine_flags, gProfileExtra.rc_thread_options, gProfileExtra.rc_thread_t_tro,
            gProfileExtra.rc_thread_ro_tro_proc, gProfileExtra.rc_thread_ro_tro_task, gProfileExtra.rc_thread_ro_tro_exc_actions,
            gProfileExtra.rc_thread_mach_exc_info_code, gProfileExtra.rc_thread_mach_exc_info_subcode,
            gProfileExtra.rc_thread_mach_exc_info_exception_type, gProfileExtra.rc_thread_mach_exc_info_os_reason,
            gProfileExtra.rc_thread_ast, gProfileExtra.rc_thread_ctid, gProfileExtra.rc_thread_machine_CpuDatap,
            gProfileExtra.rc_thread_machine_contextdata, gProfileExtra.rc_thread_machine_kstackptr,
            gProfileExtra.rc_thread_machine_upcb, gProfileExtra.rc_thread_machine_jop_pid, gProfileExtra.rc_thread_machine_rop_pid,
            gProfileExtra.rc_thread_task_threads_next, gProfileExtra.rc_thread_task_threads_prev, gProfileExtra.rc_thread_id,
            gProfileExtra.rc_thread_cthread_self, gProfileExtra.rc_thread_mutex_lck_mtx_s, gProfileExtra.rc_task_exc_guard,
            gProfileExtra.rc_task_itk_space, gProfileExtra.rc_task_map, gProfileExtra.rc_task_proc_ro, gProfileExtra.rc_task_size,
            gProfileExtra.rc_proc_task_alloc, gProfileExtra.rc_cpu_pending_ast, gProfileExtra.rc_vm_map_pmap };
        for (size_t i = 0; i < sizeof(rcvals)/sizeof(rcvals[0]); i++) if (!rcvals[i]) INV_FAIL("remote_call-field-zero");
        if (gProfileExtra.rc_cpu_pending_ast != 0x4c) INV_FAIL("cpu-pending-ast");
        if (gProfileExtra.rc_thread_machine_flags != gProfileExtra.thread_jop_flags) INV_FAIL("thread-machine-flags-mismatch");
        if (off_thread_options && gProfileExtra.rc_thread_options != off_thread_options) INV_FAIL("thread-options-mismatch");
    }
    if (gProfileExtra.scratch_size && gProfileExtra.scratch_size != 0x3000) INV_FAIL("scratch-size");
    if (gProfileExtra.trace_ring_base && gProfileExtra.trace_ring_counter &&
        gProfileExtra.trace_ring_counter != gProfileExtra.trace_ring_base + 0x18000 &&
        !(strcmp(gSelMachine, "iPhone12,8") == 0 && strcmp(gSelBuild, "24B156") == 0)) {
        INV_FAIL("trace-ring-geometry");
    }
    #undef INV_FAIL
    return true;
}

bool lara_profile_init(const char *machine, const char *build) {
    if (!machine || !machine[0]) machine = lara_profile_current_machine();
    if (!build || !build[0]) build = lara_profile_current_build();
    memset(gSelMachine, 0, sizeof(gSelMachine));
    memset(gSelBuild, 0, sizeof(gSelBuild));
    memset(gSelSource, 0, sizeof(gSelSource));
    gProfileReady = false;
    char err[128] = {0};
    if (lara_profile_load_cached_signed(machine, build, true, err, sizeof(err))) {
        strncpy(gSelMachine, machine, sizeof(gSelMachine) - 1);
        strncpy(gSelBuild, build, sizeof(gSelBuild) - 1);
        if (!lara_profile_validate_structural_invariants()) {
            printf("(offs) PROFILE INVARIANT FAIL machine=%s build=%s reason=%s\n",
                   machine, build, gProfileExtra.invariants_error);
            fflush(stdout);
            lara_err(err, sizeof(err), gProfileExtra.invariants_error);
            gProfileReady = false;
            return false;
        }
        strncpy(gSelSource, "cached-signed", sizeof(gSelSource) - 1);
        gProfileReady = true;
        printf("(offs) PROFILE SELECTED source=cached-signed machine=%s build=%s va_bits=%u slide_pin=%u\n",
               machine, build, lara_profile_va_bits(), gProfileExtra.slide_candidate_count);
        fflush(stdout);
        return true;
    }
    printf("(offs) PROFILE UNAVAILABLE machine=%s build=%s reason=%s\n",
           machine, build, err[0] ? err : "no valid cached profile");
    fflush(stdout);
    return false;
}

int lara_profile_selftest(void) {
    char sm[64], sb[32], ss[32];
    strncpy(sm, gSelMachine, sizeof(sm) - 1); sm[sizeof(sm) - 1] = 0;
    strncpy(sb, gSelBuild, sizeof(sb) - 1); sb[sizeof(sb) - 1] = 0;
    strncpy(ss, gSelSource, sizeof(ss) - 1); ss[sizeof(ss) - 1] = 0;
    bool cur = lara_profile_ready();
    bool fakeM = lara_profile_supported("iPhone99,1", "24A435");
    bool fakeB = lara_profile_supported("iPhone17,5", "FAKE999");
    bool initFake = lara_profile_init("iPhone99,1", "FAKE999");
    printf("[offsets] selftest selected=%s/%s source=%s ready=%d va_bits=%u fakeMachine=%d fakeBuild=%d initFake=%d\n",
           sm, sb, ss, cur ? 1 : 0, lara_profile_va_bits(),
           fakeM ? 1 : 0, fakeB ? 1 : 0, initFake ? 1 : 0);
    fflush(stdout);
    return (cur && !fakeM && !fakeB && !initFake) ? 0 : -1;
}
