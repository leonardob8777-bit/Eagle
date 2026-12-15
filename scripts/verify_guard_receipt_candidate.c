#include "../EagleSources/kexploit/TaskRop/EagleGuardReceiptCandidate.h"
#include <assert.h>
#include <stdio.h>

typedef struct {
    EGPlan plan;
    uint64_t values[5];
    int reads, writes, spans, identities, cpu_checks;
    int fail_read_at, fail_write_at, fail_span_at;
    int flip_identity_at, flip_cpu_at, corrupt_neighbor_after_write_at;
    bool failed_write_mutates;
    bool neighbor_corrupted;
    uint64_t corrupted_span_address;
} Mock;

static int slot(uint64_t address) {
    switch (address) {
        case 0x100: return 0;
        case 0xf8: return 1;
        case 0xfc: return 2;
        case 0x110: return 3;
        case 0x114: return 4;
        default: return -1;
    }
}

static bool read_value(Mock *mock, uint64_t address, uint64_t *value) {
    int index = slot(address);
    mock->reads++;
    if (index < 0 || mock->reads == mock->fail_read_at) return false;
    *value = mock->values[index];
    return true;
}

static bool read32(void *context, uint64_t address, uint32_t *value) {
    uint64_t wide = 0;
    if (!read_value(context, address, &wide)) return false;
    *value = (uint32_t)wide;
    return true;
}

static bool read64(void *context, uint64_t address, uint64_t *value) {
    return read_value(context, address, value);
}

static bool read_write_span(void *context, uint64_t address,
                            uint8_t out[EG_WRITE_SPAN_SIZE]) {
    Mock *mock = context;
    mock->spans++;
    if (mock->spans == mock->fail_span_at) return false;
    for (size_t i = 0; i < EG_WRITE_SPAN_SIZE; i++) out[i] = (uint8_t)(address + i);
    const uint64_t fields[5] = {0x100, 0xf8, 0xfc, 0x110, 0x114};
    const size_t widths[5] = {8, 4, 4, 4, 4};
    for (size_t i = 0; i < 5; i++) {
        if (fields[i] >= address &&
            fields[i] + widths[i] <= address + EG_WRITE_SPAN_SIZE) {
            memcpy(out + (fields[i] - address), &mock->values[i], widths[i]);
        }
    }
    if (mock->neighbor_corrupted && address == mock->corrupted_span_address) {
        out[EG_WRITE_SPAN_SIZE - 1] ^= 1;
    }
    return true;
}

static bool write_value(Mock *mock, uint64_t address,
                        uint64_t expected, uint64_t desired) {
    int index = slot(address);
    mock->writes++;
    if (index < 0 || mock->values[index] != expected) return false;
    if (mock->writes == mock->fail_write_at) {
        if (mock->failed_write_mutates) mock->values[index] = desired;
        return false;
    }
    mock->values[index] = desired;
    if (mock->writes == mock->corrupt_neighbor_after_write_at) {
        mock->neighbor_corrupted = true;
        mock->corrupted_span_address = address;
    }
    return true;
}

static bool write32(void *context, uint64_t address,
                    uint32_t expected, uint32_t desired) {
    return write_value(context, address, expected, desired);
}

static bool write64(void *context, uint64_t address,
                    uint64_t expected, uint64_t desired) {
    return write_value(context, address, expected, desired);
}

static bool thread_identity(void *context, uint64_t thread,
                            uint64_t *tro, uint64_t *ctid) {
    Mock *mock = context;
    mock->identities++;
    if (thread != mock->plan.thread) return false;
    *tro = mock->plan.tro;
    *ctid = mock->plan.ctid + (mock->identities == mock->flip_identity_at);
    return true;
}

static bool cpu_active_thread(void *context, uint64_t cpu_data, uint64_t *thread) {
    Mock *mock = context;
    mock->cpu_checks++;
    if (cpu_data != mock->plan.cpu_data) return false;
    *thread = mock->plan.thread + (mock->cpu_checks == mock->flip_cpu_at);
    return true;
}

static bool thread_cpu_data(void *context, uint64_t thread, uint64_t *cpu_data) {
    Mock *mock = context;
    if (thread != mock->plan.thread) return false;
    *cpu_data = mock->plan.cpu_data;
    return true;
}

static const EGOps ops = {
    .read32 = read32, .read64 = read64, .read_write_span = read_write_span,
    .write32_compare = write32, .write64_compare = write64,
    .thread_identity = thread_identity, .thread_cpu_data = thread_cpu_data,
    .cpu_active_thread = cpu_active_thread
};

static Mock make_mock(bool modern, bool cpu) {
    Mock mock = {0};
    mock.plan = (EGPlan) {
        .thread = 0x1000, .tro = 0x2000, .ctid = 42,
        .cpu_data = cpu ? 0x3000 : 0,
        .modern_layout = modern,
        .code_address = 0x100, .reason_address = modern ? 0xf8 : 0,
        .type_address = modern ? 0xfc : 0, .ast_address = 0x110,
        .pending_ast_address = cpu ? 0x114 : 0,
        .guard_code = 0x1234567890abcdefULL
    };
    mock.values[0] = 0;
    mock.values[1] = 5;
    mock.values[2] = 7;
    mock.values[3] = 0x40;
    mock.values[4] = 0x80;
    return mock;
}

static EGReceipt capture(Mock *mock) {
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &mock->plan, &ops, mock) == EG_CAPTURE_READY);
    assert(receipt.state == EG_CAPTURED);
    return receipt;
}

static void clear_counters(Mock *mock) {
    mock->reads = mock->writes = mock->spans = mock->identities = mock->cpu_checks = 0;
    mock->fail_read_at = mock->fail_write_at = mock->fail_span_at = 0;
    mock->flip_identity_at = mock->flip_cpu_at = 0;
    mock->corrupt_neighbor_after_write_at = 0;
    mock->neighbor_corrupted = false;
    mock->corrupted_span_address = 0;
    mock->failed_write_mutates = false;
}

static void assert_capture_refused_without_change(EGReceipt *receipt,
                                                  const EGPlan *plan,
                                                  const EGOps *operations,
                                                  Mock *mock) {
    uint8_t saved[sizeof(*receipt)];
    memcpy(saved, receipt, sizeof(saved));
    int reads = mock->reads, writes = mock->writes;
    int spans = mock->spans, identities = mock->identities;
    int cpu_checks = mock->cpu_checks;
    assert(eg_capture(receipt, plan, operations, mock) == EG_INVALID_PHASE);
    assert(memcmp(saved, receipt, sizeof(saved)) == 0);
    assert(mock->reads == reads && mock->writes == writes &&
           mock->spans == spans && mock->identities == identities &&
           mock->cpu_checks == cpu_checks);
}

static void test_capture_ownership(void) {
    EGReceipt empty = {0}; // Required initialization before first use.
    assert(eg_capture(&empty, NULL, NULL, NULL) == EG_REJECTED_CLEAN);
    assert(empty.state == EG_EMPTY);

    Mock original = make_mock(false, true);
    Mock replacement = make_mock(true, true);
    replacement.plan.ctid = 99;
    EGReceipt receipt = capture(&original);
    assert_capture_refused_without_change(&receipt, &replacement.plan,
                                          &ops, &replacement); // Captured.
    clear_counters(&original);
    assert(eg_apply(&receipt, &ops, &original) == EG_APPLY_VERIFIED);
    assert_capture_refused_without_change(&receipt, &replacement.plan,
                                          &ops, &replacement); // Applied.
    assert_capture_refused_without_change(&receipt, NULL, NULL,
                                          &replacement); // Applied.
    assert(eg_restore(&receipt, &ops, &original) == EG_RESTORE_VERIFIED);
    assert(receipt.state == EG_RESTORED);

    uint8_t restored[sizeof(receipt)];
    memcpy(restored, &receipt, sizeof(restored));
    assert(eg_capture(&receipt, NULL, NULL, NULL) == EG_REJECTED_CLEAN);
    assert(memcmp(restored, &receipt, sizeof(restored)) == 0);
    replacement.fail_read_at = 1;
    assert(eg_capture(&receipt, &replacement.plan, &ops,
                      &replacement) == EG_REJECTED_CLEAN);
    assert(memcmp(restored, &receipt, sizeof(restored)) == 0);
    replacement.fail_read_at = 0;
    assert(eg_capture(&receipt, &replacement.plan, &ops,
                      &replacement) == EG_CAPTURE_READY);
    assert(receipt.state == EG_CAPTURED &&
           receipt.plan.ctid == replacement.plan.ctid &&
           receipt.plan.modern_layout);

    Mock uncertain_mock = make_mock(false, false);
    EGReceipt uncertain = capture(&uncertain_mock);
    clear_counters(&uncertain_mock);
    uncertain_mock.fail_write_at = 1;
    assert(eg_apply(&uncertain, &ops, &uncertain_mock) == EG_UNCERTAIN);
    assert(uncertain.state == EG_UNCERTAIN_RETAINED && uncertain.write_failed);
    assert_capture_refused_without_change(&uncertain, &replacement.plan,
                                          &ops, &replacement);
    assert_capture_refused_without_change(&uncertain, NULL, NULL,
                                          &replacement);
}

int main(void) {
    test_capture_ownership();
    Mock mock = make_mock(false, true);
    EGReceipt receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    assert(mock.values[0] == mock.plan.guard_code);
    assert(mock.values[3] == (0x40 | EG_AST_GUARD));
    assert(mock.values[4] == (0x80 | EG_AST_GUARD));
    assert(eg_restore(&receipt, &ops, &mock) == EG_RESTORE_VERIFIED);
    assert(mock.values[0] == 0 && mock.values[3] == 0x40 && mock.values[4] == 0x80);
    assert(eg_restore(&receipt, &ops, &mock) == EG_INVALID_PHASE);

    mock = make_mock(true, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    assert(mock.values[1] == EG_OS_REASON_GUARD && mock.values[2] == 0);
    assert(eg_restore(&receipt, &ops, &mock) == EG_RESTORE_VERIFIED);
    assert(mock.values[1] == 5 && mock.values[2] == 7);

    mock = make_mock(false, false);
    mock.fail_read_at = 2;
    receipt = (EGReceipt){0};
    assert(eg_capture(&receipt, &mock.plan, &ops, &mock) == EG_REJECTED_CLEAN);
    assert(receipt.state == EG_EMPTY && mock.writes == 0);
    mock = make_mock(false, false);
    mock.values[3] |= EG_AST_GUARD;
    assert(eg_capture(&receipt, &mock.plan, &ops, &mock) == EG_REJECTED_CLEAN);
    mock = make_mock(false, true);
    mock.flip_cpu_at = 1;
    assert(eg_capture(&receipt, &mock.plan, &ops, &mock) == EG_REJECTED_CLEAN);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.fail_span_at = 1;
    assert(eg_apply(&receipt, &ops, &mock) == EG_REJECTED_CLEAN);
    assert(mock.writes == 0 && receipt.state == EG_EMPTY);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.fail_span_at = 2;
    assert(eg_apply(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(mock.writes == 1 && receipt.span_uncertain);
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.corrupt_neighbor_after_write_at = 1;
    assert(eg_apply(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(mock.writes == 1 && receipt.span_uncertain);
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.fail_write_at = 1;
    assert(eg_apply(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED && receipt.write_failed);
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED); // Widened writer failure is sticky.

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.fail_write_at = 2;
    mock.failed_write_mutates = true;
    assert(eg_apply(&receipt, &ops, &mock) == EG_UNCERTAIN);
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(mock.values[0] == 0 && mock.values[3] == 0x40);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.fail_read_at = 2; // First write succeeds, its readback fails.
    assert(eg_apply(&receipt, &ops, &mock) == EG_UNCERTAIN);
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    mock.flip_identity_at = 2; // The second field sees a changed ctid.
    assert(eg_apply(&receipt, &ops, &mock) == EG_UNCERTAIN);
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_RESTORE_VERIFIED);

    mock = make_mock(false, true);
    receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    clear_counters(&mock);
    mock.flip_cpu_at = 1;
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED && mock.values[4] == (0x80 | EG_AST_GUARD));

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    mock.values[3] = 0x4321; // Concurrent kernel change, do not overwrite it.
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(mock.values[3] == 0x4321 && receipt.state == EG_UNCERTAIN_RETAINED);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    clear_counters(&mock);
    mock.values[0] = 0; // The field looks restored, but a neighboring byte changed.
    mock.neighbor_corrupted = true;
    mock.corrupted_span_address = 0x100;
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED);

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    clear_counters(&mock);
    mock.neighbor_corrupted = true;
    mock.corrupted_span_address = 0x100;
    assert(eg_restore(&receipt, &ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED);
    assert(mock.values[0] == mock.plan.guard_code); // No blind code-field restore.

    mock = make_mock(false, false);
    receipt = capture(&mock);
    clear_counters(&mock);
    assert(eg_apply(&receipt, &ops, &mock) == EG_APPLY_VERIFIED);
    mock.values[3] = 0x40; // The AST field and its entire span are already original.
    clear_counters(&mock);
    assert(eg_restore(&receipt, &ops, &mock) == EG_RESTORE_VERIFIED);
    assert(mock.values[0] == 0 && mock.values[3] == 0x40);

    mock = make_mock(false, false);
    mock.plan.code_address = 0x110; // Overlapping code and AST fields.
    receipt = (EGReceipt){0};
    assert(eg_capture(&receipt, &mock.plan, &ops, &mock) == EG_REJECTED_CLEAN);
    assert(mock.writes == 0);

    puts("PASS: EXC_GUARD receipt ownership, fault, and full-span Restore scenarios");
    return 0;
}
