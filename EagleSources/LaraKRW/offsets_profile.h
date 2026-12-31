#include "LaraKRW_prefix.h"
//
//  offsets_profile.h
//  lara
//
//  Runtime/bundled offsets profile selected by hw.machine + kern.osversion,
//  signed remote profile cache, and compiled 24A435 fallback.
//  Fail-closed for unknown/incomplete builds or invalid signatures.
//

#ifndef offsets_profile_h
#define offsets_profile_h

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t proc_p_fd;
    uint32_t filedesc_fd_ofiles;
    uint32_t fileproc_fp_glob;
    uint32_t fileglob_fg_data;
    uint32_t socket_rcv_queue;
    uint32_t socket_rcv_tail;
    uint32_t socket_rcv_flags;
    uint32_t socket_sb_cc;
    uint32_t socket_sb_hiwat;
    uint32_t socket_sb_mbcnt;
    uint32_t socket_sb_mbmax;
    uint32_t socket_sb_ctl;
    uint32_t socket_sb_lowat;
    uint32_t socket_sb_mb;
    uint32_t socket_sb_mbtail;
    uint32_t socket_sb_lastrecord;
    uint32_t socket_sb_idealsize;
    uint32_t socket_sb_flags;
    uint32_t mbuf_m_next;
    uint32_t mbuf_m_nextpkt;
    uint32_t mbuf_m_data;
    uint32_t mbuf_m_len;
    uint32_t mbuf_m_type;
    uint32_t mbuf_m_flags;
    uint32_t mbuf_m_ext_buf;
    uint32_t mbuf_m_ext_free;
    uint32_t mbuf_m_ext_size;
    uint32_t mbuf_m_ext_arg;
    uint32_t mbuf_m_ext_refflags;
    uint32_t pmap_root_tte;
    uint32_t pmap_root_ttep;
    uint64_t ptov_enabled;
    uint64_t ptov_count_pointer;
    uint64_t ptov_table_pointer;
    uint64_t socket_debug;
    uint64_t socket_pid_hash_descriptor;
} lara_carrier_offsets_t;

extern lara_carrier_offsets_t gCarrierOffsets;

typedef struct {
    uint64_t static_kernel_base;
    uint64_t text_exec_base;
    uint64_t image_size;
    uint64_t allproc;
    uint64_t kernproc;
    uint64_t rootvnode;
    uint64_t ane_helper;
    uint64_t ane_consumer;
    uint64_t ane_immediate_caller;
    uint64_t host_stats_umull_site;
    uint64_t trace_ring_base;
    uint64_t trace_ring_counter;
    uint64_t scratch_base;
    uint64_t scratch_size;
    uint64_t host_vm_info64_control_base;
    uint64_t host_vm_info64_data_base;
    uint64_t bulk_read_control_base;
    uint64_t bulk_read_data_base;
    uint64_t bulk_read_ack_control_base;
    uint64_t bulk_read_ack_data_base;
    uint32_t vm_map_pmap;
    uint32_t proc_task_alloc;
    uint32_t task_proc_ro;
    uint32_t task_size;
    uint32_t thread_machine_cpudatap;
    uint32_t thread_id;
    uint32_t thread_jop_flags;
    uint32_t thread_cthread_self;
    uint32_t thread_ro_tro_exc_actions;
    uint32_t thread_mach_exc_info_subcode;
    uint32_t ane_frame_size;
    uint32_t read_post_object_link_offset;
    uint32_t read_sink_low_plane;
    uint32_t write_low_plane;
    uint32_t exact_bind_vector_offset;
    uint32_t hwx_cpusubtype;
    uint32_t zero_map_count;
    uint64_t capabilities;
    uint32_t va_bits;
    // va_layout (signed profile kernel VA layout / top-byte tag metadata)
    bool va_layout_valid;
    uint64_t va_mask;
    uint64_t va_sign_bit;
    uint64_t va_sign_extend_mask;
    bool va_top_byte_tag;
    uint32_t va_tag_bits;
    uint64_t va_tag_mask;
    uint32_t va_tag_shift;
    bool va_preserve_tag;
    uint64_t va_canonical_top_byte;
    uint64_t va_kernel_lo[4], va_kernel_hi[4];
    uint32_t va_kernel_range_count;
    // slide_leak (signed profile decmpfs leak trigger availability/params)
    bool slide_leak_valid;
    char slide_leak_preferred[32];
    bool slide_leak_lzfse_available;
    bool slide_leak_resourcefork_available;
    uint32_t sl_magic, sl_type, sl_uncompressed_size, sl_plain_len, sl_cut;
    uint32_t sl_max_miss, sl_kpage_off, sl_pread_size, sl_msync_invalidate;
    uint32_t sl_scan_min_links, sl_scan_stack_page_size, sl_dedupe;
    uint32_t sl_groom_park_threads, sl_groom_park_pool, sl_groom_stack_size;
    uint64_t sl_groom_squeeze_chunk, sl_groom_squeeze_margin;
    uint32_t sl_groom_stack_collect_tick;
    // slide_pin (optional; signed profile KASLR leak LR vote data)
    bool slide_pin_valid;
    uint64_t slide_min;
    uint64_t slide_max;
    uint64_t slide_step;
    uint64_t slide_low_mask;
    uint32_t slide_low_bits;
    uint32_t slide_min_hits;
    uint32_t slide_min_distinct;
    uint32_t slide_min_ratio;
    bool slide_require_all;
    uint32_t slide_candidate_count;
    uint64_t slide_candidates_low36[16];
    uint64_t slide_candidates_va[16];
    // per-build ANE template crafting (signed profile.ane_template, CI schema)
    bool ane_template_valid;
    bool ane_template_has_hash;
    uint64_t ane_template_size;
    uint8_t ane_template_sha256[32];
    uint32_t at_slots_x20_lo, at_slots_x20_hi, at_slots_x21_lo, at_slots_x21_hi;
    uint32_t at_slots_x28_lo, at_slots_x28_hi, at_slots_x20_add, at_slots_x28_add;
    uint32_t at_store_offset;
    uint32_t at_read_resource_offset, at_read_pointer_offset, at_read_final_offset;
    uint32_t at_read_v_sub, at_read_delta20, at_read_delta28;
    uint32_t at_benign_v64_low, at_benign_v64_high, at_benign_delta20, at_benign_delta28;
    uint32_t at_write_delta28, at_write_delta20;
    uint32_t at_read_out_offset; // optional; sel0 out field (0x80)
    uint32_t po_r_p_x21_lo, po_r_p_x21_hi, po_r_p_x20_add, po_r_p_x28_add;
    uint32_t po_r_v64_lo, po_r_v64_hi, po_r_delta20, po_r_delta28;
    uint32_t po_w_p_x20_lo, po_w_p_x20_hi, po_w_p_x21_lo, po_w_p_x21_hi;
    uint32_t po_w_p_x28_add, po_w_p_x20_add;
    uint32_t po_w_x20_lo_value, po_w_x20_lo_zero, po_w_x20_hi_value, po_w_x20_hi_zero;
    uint32_t po_w_x21_lo_value, po_w_x21_lo_zero, po_w_x21_hi_value, po_w_x21_hi_zero;
    uint32_t po_w_x28_add_zero, po_w_x28_add_value, po_w_x20_add_zero, po_w_x20_add_zero2;
    // Sealed Terminus-style profile blocks (ios-offsets-db eeb72393)
    bool templates_valid;
    uint8_t templates_catalog_sha[32];
    char templates_read_name[64], templates_write_name[64], templates_exact_name[64], templates_zero_name[64];
    uint64_t templates_read_size, templates_write_size, templates_exact_size, templates_zero_size;
    uint8_t templates_read_sha[32], templates_write_sha[32], templates_exact_sha[32], templates_zero_sha[32];
    bool read_relay_valid;
    uint64_t relay_host_control, relay_host_data;
    uint32_t relay_host_size, relay_zero_map, relay_read_low, relay_read_high, relay_write_low, relay_write_high;
    uint32_t relay_link_offset, relay_exact_bind;
    char relay_variant[16];
    bool bulk_read_valid;
    uint64_t bulk_control_base, bulk_data_base, bulk_ack_control_base, bulk_ack_data_base;
    uint32_t bulk_flavor, bulk_count, bulk_ack_flavor, bulk_ack_count;
    bool remote_call_valid;
    uint32_t rc_thread_machine_flags, rc_thread_options, rc_thread_t_tro, rc_thread_ro_tro_proc, rc_thread_ro_tro_task, rc_thread_ro_tro_exc_actions;
    uint32_t rc_thread_mach_exc_info_code, rc_thread_mach_exc_info_subcode, rc_thread_mach_exc_info_exception_type, rc_thread_mach_exc_info_os_reason;
    uint32_t rc_thread_ast, rc_thread_ctid, rc_thread_machine_CpuDatap, rc_thread_machine_contextdata, rc_thread_machine_kstackptr, rc_thread_machine_upcb;
    uint32_t rc_thread_machine_jop_pid, rc_thread_machine_rop_pid, rc_thread_task_threads_next, rc_thread_task_threads_prev, rc_thread_id, rc_thread_cthread_self, rc_thread_mutex_lck_mtx_s;
    uint32_t rc_task_exc_guard, rc_task_itk_space, rc_task_map, rc_task_proc_ro, rc_task_size, rc_proc_task_alloc, rc_cpu_pending_ast, rc_vm_map_pmap;
    bool carrier_block_valid;
    char carrier_ane_generation[8];
    bool invariants_checked;
    char invariants_error[128];
} lara_profile_extra_t;

extern lara_profile_extra_t gProfileExtra;
uint32_t lara_profile_va_bits(void);
bool lara_profile_is_wide_va(void);
// Canonicalize a kernel pointer by the profile VA width (strips top-byte
// MTE tags and PAC bits) for range/validity checks only.
uint64_t lara_profile_normalize_ptr(uint64_t raw);
// Pointer suitable for passing back to kread/kwrite: strips PAC bits but
// preserves the wide-VA MTE tag in bits 59:56 while canonicalizing bits 63:60
// to 0xf (va_bits >= 42). Non-kernel inputs stay canonical (callers gate with
// lara_profile_is_logical_kptr / kread64).
uint64_t lara_profile_preserve_ptr(uint64_t raw);
// Combine a resolved pointer with the wide-VA low-nibble MTE tag from raw
// (bits 59:56), canonicalizing the high nibble to 0xf.
uint64_t lara_profile_preserve_tag(uint64_t raw, uint64_t resolved);
// Observe a raw pointer read from kernel memory (wide-VA tag-mode detection).
void lara_profile_note_raw_ptr(uint64_t raw);
bool lara_profile_is_kptr(uint64_t raw);
// True only if raw is already a logical pointer (wide-VA bits 63:60 == 0xf
// and canonical address bits), not a raw PAC-signed pointer.
bool lara_profile_is_logical_kptr(uint64_t raw);
bool lara_profile_is_kernel_va(uint64_t raw);
bool lara_profile_ready(void);
const char *lara_profile_pubkey_fpr(void);

// Select and apply the profile for machine+build. Order: verified cached
// signed profile -> bundled JSON -> 24A435 hardcoded fallback. Returns false
// for unknown/incomplete builds (fail-closed).
bool lara_profile_init(const char *machine, const char *build);
// Validate availability without mutating globals (used by rcdump3 selftest).
bool lara_profile_supported(const char *machine, const char *build);
// Current device identity helpers.
const char *lara_profile_current_machine(void);
const char *lara_profile_current_build(void);
const char *lara_profile_current_kernel_uuid(void);
const char *lara_profile_selected_machine(void);
const char *lara_profile_selected_build(void);
const char *lara_profile_selected_source(void);
int lara_profile_selftest(void);

// Remote signed profile verification/validation.
// Envelope schema lara-profile-signed/v1: payload_b64 (or payload object/flat
// minus signature) + Ed25519 signature verified with the embedded public key.
// Returns true only if signature, machine/build, schema, completeness (68 lara
// offsets + carrier keys) and optional kernel_uuid all match.
bool lara_profile_verify_signed_bytes(const uint8_t *bytes, size_t len,
                                      const char *machine, const char *build,
                                      bool apply, char *err, size_t errsz);
// Verify the cached signed envelope for machine+build (optionally applying it).
bool lara_profile_load_cached_signed(const char *machine, const char *build,
                                     bool apply, char *err, size_t errsz);
// Validate/apply an unsigned payload JSON (no signature check; internal use).
bool lara_profile_validate_payload_bytes(const uint8_t *bytes, size_t len,
                                         const char *machine, const char *build,
                                         bool apply, char *err, size_t errsz);
// Cache location helpers (Library/Caches/offsets_profiles/<machine>-<build>.signed.json).
const char *lara_profile_cache_dir(void);
const char *lara_profile_cached_path(const char *machine, const char *build);


#ifdef __cplusplus
}
#endif

#endif /* offsets_profile_h */
