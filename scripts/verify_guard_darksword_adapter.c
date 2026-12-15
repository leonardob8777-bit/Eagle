#include "fixtures/EagleGuardDarkSwordAdapterCandidate.h"
#include <assert.h>
#include <stdio.h>

static int reads, writes32, writes64, fail_read_at;
static bool deny_writes, zero_ctid, stale_cpu_binding;

bool ds_kread_checked(uint64_t address, void *out, uint64_t size) {
    reads++;
    if (reads == fail_read_at) return false;
    uint64_t value = 0;
    if (address == 0x1020 && size == 8) value = 0x3000;
    else if (address == 0x1028 && size == 4) value = zero_ctid ? 0 : 42;
    else if (address == 0x1040 && size == 8)
        value = stale_cpu_binding ? 0x2100 : 0x2000;
    else if (address == 0x2030 && size == 8) value = 0x1000;
    else if (address == 0x4000 && size == 4) value = 0;
    else if (address == 0x4000 && size == 8) value = 0x1122334455667788ULL;
    else if (address == 0x4000 && size == EG_WRITE_SPAN_SIZE) {
        memset(out, 0x5a, (size_t)size);
        return true;
    } else return false;
    memcpy(out, &value, (size_t)size);
    return true;
}

bool ds_kwrite32_checked_compare(uint64_t address,
                                 uint32_t expected, uint32_t desired) {
    writes32++;
    return !deny_writes && address == 0x4000 && expected == 0 && desired == 1;
}

bool ds_kwrite64_checked_compare(uint64_t address,
                                 uint64_t expected, uint64_t desired) {
    writes64++;
    return !deny_writes && address == 0x4000 && expected == 2 && desired == 3;
}

static void reset(void) {
    reads = writes32 = writes64 = fail_read_at = 0;
    deny_writes = zero_ctid = stale_cpu_binding = false;
}

int main(void) {
    EGDarkSwordOffsets offsets = {
        .tro_offset = 0x20, .ctid_offset = 0x28,
        .thread_cpu_data_offset = 0x40,
        .cpu_active_thread_offset = 0x30
    };
    uint64_t tro = 0, ctid = 0, cpu_data = 0, active = 0;
    reset();
    assert(egds_guard_ops.thread_identity(&offsets, 0x1000, &tro, &ctid));
    assert(tro == 0x3000 && ctid == 42 && reads == 2);
    assert(egds_guard_ops.thread_cpu_data(&offsets, 0x1000, &cpu_data));
    assert(cpu_data == 0x2000 && reads == 3);
    assert(egds_guard_ops.cpu_active_thread(&offsets, 0x2000, &active));
    assert(active == 0x1000 && reads == 4);
    reset();
    stale_cpu_binding = true;
    assert(egds_guard_ops.thread_cpu_data(&offsets, 0x1000, &cpu_data));
    assert(cpu_data == 0x2100);
    reset();
    offsets.thread_cpu_data_offset = 0;
    assert(!egds_guard_ops.thread_cpu_data(&offsets, 0x1000, &cpu_data));
    assert(reads == 0);
    offsets.thread_cpu_data_offset = 0x40;
    reset();
    zero_ctid = true;
    assert(!egds_guard_ops.thread_identity(&offsets, 0x1000, &tro, &ctid));
    reset();
    fail_read_at = 2;
    assert(!egds_guard_ops.thread_identity(&offsets, 0x1000, &tro, &ctid));
    reset();
    offsets.ctid_offset = 0;
    assert(!egds_guard_ops.thread_identity(&offsets, 0x1000, &tro, &ctid));
    assert(reads == 0);
    offsets.ctid_offset = 0x28;
    assert(!egds_guard_ops.thread_identity(&offsets, UINT64_MAX - 0x10, &tro, &ctid));
    assert(reads == 0);
    reset();
    offsets.cpu_active_thread_offset = 0;
    assert(!egds_guard_ops.cpu_active_thread(&offsets, 0x2000, &active));
    assert(reads == 0);
    offsets.cpu_active_thread_offset = 0x30;

    uint32_t narrow = UINT32_MAX;
    uint64_t wide = 0;
    uint8_t span[EG_WRITE_SPAN_SIZE] = {0};
    reset();
    assert(egds_guard_ops.read32(&offsets, 0x4000, &narrow) && narrow == 0);
    assert(egds_guard_ops.read64(&offsets, 0x4000, &wide) &&
           wide == 0x1122334455667788ULL);
    assert(egds_guard_ops.read_write_span(&offsets, 0x4000, span));
    for (size_t i = 0; i < sizeof(span); i++) assert(span[i] == 0x5a);
    reset();
    narrow = UINT32_MAX;
    fail_read_at = 1;
    assert(!egds_guard_ops.read32(&offsets, 0x4000, &narrow));
    assert(narrow == UINT32_MAX);
    assert(!egds_guard_ops.read32(&offsets, 0x4000, NULL));
    assert(reads == 1);

    reset();
    assert(egds_guard_ops.write32_compare(&offsets, 0x4000, 0, 1));
    assert(egds_guard_ops.write64_compare(&offsets, 0x4000, 2, 3));
    assert(writes32 == 1 && writes64 == 1);
    deny_writes = true;
    assert(!egds_guard_ops.write32_compare(&offsets, 0x4000, 0, 1));
    assert(!egds_guard_ops.write64_compare(&offsets, 0x4000, 2, 3));

    puts("PASS: candidate DarkSword adapter maps checked reads, 32-byte span, identities and writers");
    return 0;
}
