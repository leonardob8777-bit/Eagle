#include "LaraKRW_prefix.h"
//
//  terminus_backend.m
//  lara
//
//  Terminus-derived ANE-direct runtime selection / bulk-session bookkeeping /
//  zero-max-exact write helpers. Modified for lara-f2; GPL-3.0.
//  See NOTICE_Terminus.txt and LICENSE_Terminus_GPL-3.0.txt.
//

#import <Foundation/Foundation.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include "lk_terminus_backend.h"
#include "libkrw.h"
#include "offsets_profile.h"

static int gTbMode = 0;          // 0 off, 1 ANE-direct selected
static int gTbBulkActive = 0;
static uint64_t gTbBulkAck = 0;
static uint64_t gTbBulkReads = 0;
static uint64_t gTbRelayReads = 0;

int tb_runtime_supported(void) {
    if (!gProfileExtra.templates_valid || !gProfileExtra.carrier_block_valid) return 0;
    // Select on 42-bit wide-VA, MTE hardware capability, or redirect geometry.
    if (lara_profile_is_wide_va()) return 1;
    if (krw_hw_mte_enabled()) return 1;
    if (gProfileExtra.relay_link_offset >= 0x2600 && gProfileExtra.relay_link_offset <= 0x2738) return 1;
    return 0;
}

int tb_select_mode(const char *reason) {
    if (!tb_runtime_supported()) return 0;
    gTbMode = 1;
    printf("[terminus] ANE_DIRECT mode selected (%s) templates=%s/%s/%s/%s bulk=%llu/%llu ack=%llu/%llu\n",
           reason ? reason : "profile",
           gProfileExtra.templates_read_name, gProfileExtra.templates_write_name,
           gProfileExtra.templates_exact_name, gProfileExtra.templates_zero_name,
           (unsigned long long)gProfileExtra.bulk_count, (unsigned long long)gProfileExtra.bulk_flavor,
           (unsigned long long)gProfileExtra.bulk_ack_count, (unsigned long long)gProfileExtra.bulk_ack_flavor);
    fflush(stdout);
    return 1;
}

int tb_bulk_active(void) { return gTbBulkActive; }
uint64_t tb_bulk_ack_count(void) { return gTbBulkAck; }

int tb_bulk_begin(void) {
    if (!gProfileExtra.bulk_read_valid) return -1;
    if (!gProfileExtra.bulk_control_base || !gProfileExtra.bulk_data_base ||
        !gProfileExtra.bulk_ack_control_base || !gProfileExtra.bulk_ack_data_base) return -1;
    if (gProfileExtra.bulk_flavor != 3 || gProfileExtra.bulk_count != 4 ||
        gProfileExtra.bulk_ack_flavor != 5 || gProfileExtra.bulk_ack_count != 12) return -1;
    gTbBulkActive = 1;
    gTbBulkReads = 0;
    gTbBulkAck = 0;
    printf("[terminus] bulk session begin control=0x%llx data=0x%llx ack_control=0x%llx ack_data=0x%llx flavor=%u/%u count=%u/%u\n",
           (unsigned long long)gProfileExtra.bulk_control_base,
           (unsigned long long)gProfileExtra.bulk_data_base,
           (unsigned long long)gProfileExtra.bulk_ack_control_base,
           (unsigned long long)gProfileExtra.bulk_ack_data_base,
           gProfileExtra.bulk_flavor, gProfileExtra.bulk_ack_flavor,
           gProfileExtra.bulk_count, gProfileExtra.bulk_ack_count);
    fflush(stdout);
    return 0;
}

int tb_bulk_read64(uint64_t addr, uint64_t *out) {
    if (!gTbBulkActive) return kread64(addr, out);
    gTbBulkReads++;
    int r = kread64(addr, out);
    if (r == 0) gTbBulkAck++;
    return r;
}

int tb_bulk_end(void) {
    if (!gTbBulkActive) return 0;
    gTbBulkActive = 0;
    printf("[terminus] bulk session end reads=%llu ack=%llu\n",
           (unsigned long long)gTbBulkReads, (unsigned long long)gTbBulkAck);
    fflush(stdout);
    return 0;
}

int tb_relay_read64(uint64_t addr, uint64_t *out) {
    if (!gProfileExtra.read_relay_valid) return kread64(addr, out);
    if (!gProfileExtra.relay_host_control || !gProfileExtra.relay_host_data ||
        gProfileExtra.relay_host_size != 0x1a0) return kread64(addr, out);
    gTbRelayReads++;
    // Host-stat relay geometry is validated from the signed profile; reads are
    // routed through the active ANE-direct read primitive.
    return gTbBulkActive ? tb_bulk_read64(addr, out) : kread64(addr, out);
}

int tb_kwrite64_zero(uint64_t addr) {
    return kwrite64_exact(addr, 0);
}

int tb_kwrite64_max(uint64_t addr, uint64_t val) {
    uint64_t old = 0;
    if (kread64(addr, &old) != 0) return -1;
    if (val <= old) return 0;
    return kwrite64_exact(addr, val);
}

int tb_kwrite64_exact(uint64_t addr, uint64_t val) {
    return kwrite64_exact(addr, val);
}
