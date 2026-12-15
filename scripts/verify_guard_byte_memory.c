#include "../EagleSources/kexploit/TaskRop/EagleGuardReceiptCandidate.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

#define BYTE_BASE UINT64_C(0x100)
#define BYTE_COUNT 0x1000

typedef struct {
    EGPlan plan;
    uint8_t bytes[BYTE_COUNT];
    int reads;
    int writes;
    int fail_write_at;
    int partial_mode;
    int corrupt_after_write_at;
    int identity_calls;
    int cpu_calls;
    bool change_identity_after_first;
    bool mismatch_cpu;
    bool change_cpu_after_first;
    bool stale_thread_cpu_binding;
    int late_mutation_after_writes;
    uint64_t late_mutation_address;
    bool mutated_at_final_identity;
} ByteMock;

static bool byte_range(uint64_t address, size_t size) {
    return address >= BYTE_BASE && size <= BYTE_COUNT &&
        address - BYTE_BASE <= BYTE_COUNT - size;
}

static bool byte_read(void *context, uint64_t address, void *out, size_t size) {
    ByteMock *mock = context;
    mock->reads++;
    if (!byte_range(address, size)) return false;
    memcpy(out, mock->bytes + (address - BYTE_BASE), size);
    return true;
}

static bool byte_read32(void *context, uint64_t address, uint32_t *out) {
    return byte_read(context, address, out, sizeof(*out));
}

static bool byte_read64(void *context, uint64_t address, uint64_t *out) {
    return byte_read(context, address, out, sizeof(*out));
}

static bool byte_span(void *context, uint64_t address,
                      uint8_t out[EG_WRITE_SPAN_SIZE]) {
    return byte_read(context, address, out, EG_WRITE_SPAN_SIZE);
}

static bool byte_write(ByteMock *mock, uint64_t address,
                       uint64_t expected, uint64_t desired, size_t width) {
    mock->writes++;
    if (!byte_range(address, EG_WRITE_SPAN_SIZE)) return false;
    uint8_t block[EG_WRITE_SPAN_SIZE];
    memcpy(block, mock->bytes + (address - BYTE_BASE), sizeof(block));
    uint64_t observed = 0;
    memcpy(&observed, block, width);
    if (observed != expected) return false;
    if (mock->writes == mock->fail_write_at) {
        // Model a native 32-byte transport that reports failure after it has
        // changed only part of the block. Both logical and adjacent bytes are
        // backed by the same byte array.
        if (mock->partial_mode == 1) memcpy(block, &desired, width);
        block[24] ^= UINT8_C(0x40);
        memcpy(mock->bytes + (address - BYTE_BASE), block, sizeof(block));
        return false;
    }
    memcpy(block, &desired, width);
    if (mock->writes == mock->corrupt_after_write_at) block[24] ^= UINT8_C(0x40);
    memcpy(mock->bytes + (address - BYTE_BASE), block, sizeof(block));
    return true;
}

static bool byte_write32(void *context, uint64_t address,
                         uint32_t expected, uint32_t desired) {
    return byte_write(context, address, expected, desired, sizeof(desired));
}

static bool byte_write64(void *context, uint64_t address,
                         uint64_t expected, uint64_t desired) {
    return byte_write(context, address, expected, desired, sizeof(desired));
}

static bool byte_identity(void *context, uint64_t thread,
                          uint64_t *tro, uint64_t *ctid) {
    ByteMock *mock = context;
    if (thread != mock->plan.thread) return false;
    mock->identity_calls++;
    // Model a concurrent write after the last Restore field was read back,
    // but before the receipt is marked restored.
    if (mock->late_mutation_after_writes && !mock->mutated_at_final_identity &&
        mock->writes == mock->late_mutation_after_writes) {
        assert(byte_range(mock->late_mutation_address, 1));
        mock->bytes[mock->late_mutation_address - BYTE_BASE] ^= UINT8_C(0x40);
        mock->mutated_at_final_identity = true;
    }
    *tro = mock->plan.tro;
    *ctid = mock->plan.ctid +
        (mock->change_identity_after_first && mock->identity_calls > 1);
    return true;
}

static bool byte_active(void *context, uint64_t cpu_data, uint64_t *thread) {
    ByteMock *mock = context;
    if (cpu_data != mock->plan.cpu_data) return false;
    mock->cpu_calls++;
    *thread = mock->plan.thread + mock->mismatch_cpu +
        (mock->change_cpu_after_first && mock->cpu_calls > 1);
    return true;
}

static bool byte_thread_cpu_data(void *context, uint64_t thread,
                                 uint64_t *cpu_data) {
    ByteMock *mock = context;
    if (thread != mock->plan.thread) return false;
    *cpu_data = mock->plan.cpu_data +
        (mock->stale_thread_cpu_binding ? UINT64_C(0x100) : 0);
    return true;
}

static const EGOps byte_ops = {
    .read32 = byte_read32, .read64 = byte_read64,
    .read_write_span = byte_span,
    .write32_compare = byte_write32, .write64_compare = byte_write64,
    .thread_identity = byte_identity, .thread_cpu_data = byte_thread_cpu_data,
    .cpu_active_thread = byte_active
};

static void put32(ByteMock *mock, uint64_t address, uint32_t value) {
    assert(byte_range(address, sizeof(value)));
    memcpy(mock->bytes + (address - BYTE_BASE), &value, sizeof(value));
}

static void put64(ByteMock *mock, uint64_t address, uint64_t value) {
    assert(byte_range(address, sizeof(value)));
    memcpy(mock->bytes + (address - BYTE_BASE), &value, sizeof(value));
}

static uint64_t get_value(ByteMock *mock, uint64_t address, size_t width) {
    assert(byte_range(address, width));
    uint64_t value = 0;
    memcpy(&value, mock->bytes + (address - BYTE_BASE), width);
    return value;
}

static ByteMock make_bytes(void) {
    ByteMock mock = {0};
    mock.plan = (EGPlan) {
        .thread = 0x100, .tro = 0x5000, .ctid = 43,
        .cpu_data = 0x160, .modern_layout = true,
        .code_address = 0x120, .reason_address = 0x118,
        .type_address = 0x11c, .ast_address = 0x150,
        .pending_ast_address = 0x180,
        .guard_code = UINT64_C(0x1234567890abcdef)
    };
    assert(mock.plan.reason_address == mock.plan.code_address - 8);
    assert(mock.plan.type_address == mock.plan.code_address - 4);
    for (size_t i = 0; i < sizeof(mock.bytes); i++) {
        mock.bytes[i] = (uint8_t)(i ^ 0x5a);
    }
    put32(&mock, mock.plan.reason_address, 5);
    put32(&mock, mock.plan.type_address, 7);
    put64(&mock, mock.plan.code_address, 0);
    put32(&mock, mock.plan.ast_address, 0x40);
    put32(&mock, mock.plan.pending_ast_address, 0x80);
    return mock;
}

static EGLayoutOffsets make_layout(bool modern) {
    return (EGLayoutOffsets) {
        .modern_layout = modern, .code_offset = 0x20,
        .reason_offset = modern ? 0x18 : 0,
        .type_offset = modern ? 0x1c : 0,
        .ast_offset = 0x50, .pending_ast_offset = 0x20
    };
}

static void assert_empty_plan(const EGPlan *plan) {
    const uint8_t *bytes = (const uint8_t *)plan;
    for (size_t i = 0; i < sizeof(*plan); i++) assert(bytes[i] == 0);
}

static void test_modern_overlap(void) {
    ByteMock mock = make_bytes();
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGLayoutOffsets layout = make_layout(true);
    EGPlan built = {0};
    assert(eg_build_plan(&built, &layout, mock.plan.thread,
                         mock.plan.cpu_data, mock.plan.guard_code,
                         &byte_ops, &mock));
    assert(built.code_address == mock.plan.code_address &&
           built.reason_address == mock.plan.reason_address &&
           built.type_address == mock.plan.type_address &&
           built.ast_address == mock.plan.ast_address &&
           built.pending_ast_address == mock.plan.pending_ast_address &&
           built.tro == mock.plan.tro && built.ctid == mock.plan.ctid);
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &built, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_APPLY_VERIFIED);
    assert(get_value(&mock, mock.plan.reason_address, 4) == EG_OS_REASON_GUARD);
    assert(get_value(&mock, mock.plan.type_address, 4) == 0);
    assert(get_value(&mock, mock.plan.code_address, 8) == mock.plan.guard_code);
    assert(get_value(&mock, mock.plan.ast_address, 4) == (0x40 | EG_AST_GUARD));
    assert(get_value(&mock, mock.plan.pending_ast_address, 4) == (0x80 | EG_AST_GUARD));
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_RESTORE_VERIFIED);
    assert(memcmp(original, mock.bytes, sizeof(original)) == 0);
}

static void expect_build_rejected(ByteMock *mock, EGLayoutOffsets *layout,
                                  uint64_t thread, uint64_t cpu_data) {
    EGPlan plan;
    memset(&plan, 0xa5, sizeof(plan));
    assert(!eg_build_plan(&plan, layout, thread, cpu_data,
                          mock->plan.guard_code, &byte_ops, mock));
    assert_empty_plan(&plan);
    assert(mock->writes == 0);
}

static void test_plan_constructor_rejections(void) {
    ByteMock mock = make_bytes();
    EGLayoutOffsets layout = make_layout(true);
    layout.reason_offset = layout.code_offset - 4;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    layout.type_offset = layout.code_offset - 8;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    layout.ast_offset = layout.code_offset;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    layout.pending_ast_offset = 0;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    expect_build_rejected(&mock, &layout, UINT64_MAX - 0x10, mock.plan.cpu_data);
    expect_build_rejected(&mock, &layout, mock.plan.thread, UINT64_MAX - 0x10);

    mock = make_bytes();
    layout = make_layout(true);
    mock.mismatch_cpu = true;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    mock.change_cpu_after_first = true;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    mock.change_identity_after_first = true;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(true);
    mock.plan.ctid = 0;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    layout = make_layout(false);
    layout.reason_offset = 0x18;
    expect_build_rejected(&mock, &layout, mock.plan.thread, mock.plan.cpu_data);

    mock = make_bytes();
    EGPlan invalid = mock.plan;
    invalid.reason_address = invalid.code_address - 4;
    assert(!eg_addresses_valid(&invalid));
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &invalid, &byte_ops, &mock) == EG_REJECTED_CLEAN);
    assert(mock.reads == 0 && mock.writes == 0);

    EGOps without_cpu = byte_ops;
    without_cpu.cpu_active_thread = NULL;
    EGPlan empty;
    memset(&empty, 0xa5, sizeof(empty));
    assert(!eg_build_plan(&empty, &layout, mock.plan.thread,
                          mock.plan.cpu_data, mock.plan.guard_code,
                          &without_cpu, &mock));
    assert_empty_plan(&empty);

    without_cpu = byte_ops;
    without_cpu.thread_cpu_data = NULL;
    memset(&empty, 0xa5, sizeof(empty));
    assert(!eg_build_plan(&empty, &layout, mock.plan.thread,
                          mock.plan.cpu_data, mock.plan.guard_code,
                          &without_cpu, &mock));
    assert_empty_plan(&empty);
}

static void test_legacy_constructor(void) {
    ByteMock mock = make_bytes();
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGLayoutOffsets layout = make_layout(false);
    EGPlan built = {0};
    assert(eg_build_plan(&built, &layout, mock.plan.thread,
                         mock.plan.cpu_data, mock.plan.guard_code,
                         &byte_ops, &mock));
    assert(!built.modern_layout && built.reason_address == 0 &&
           built.type_address == 0 &&
           built.code_address == mock.plan.code_address &&
           built.pending_ast_address == mock.plan.pending_ast_address);
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &built, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_APPLY_VERIFIED);
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_RESTORE_VERIFIED);
    assert(memcmp(original, mock.bytes, sizeof(original)) == 0);

    // Legacy without a CPU receipt remains valid when the CPU callback is
    // unavailable; it cannot publish a pending-AST address accidentally.
    mock = make_bytes();
    memcpy(original, mock.bytes, sizeof(original));
    EGOps no_cpu = byte_ops;
    no_cpu.thread_cpu_data = NULL;
    no_cpu.cpu_active_thread = NULL;
    memset(&built, 0, sizeof(built));
    assert(eg_build_plan(&built, &layout, mock.plan.thread, 0,
                         mock.plan.guard_code, &no_cpu, &mock));
    assert(built.cpu_data == 0 && built.pending_ast_address == 0);
    memset(&receipt, 0, sizeof(receipt));
    assert(eg_capture(&receipt, &built, &no_cpu, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &no_cpu, &mock) == EG_APPLY_VERIFIED);
    assert(eg_restore(&receipt, &no_cpu, &mock) == EG_RESTORE_VERIFIED);
    assert(memcmp(original, mock.bytes, sizeof(original)) == 0);
}

static void test_partial_transport(int mode) {
    ByteMock mock = make_bytes();
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    mock.fail_write_at = 1;
    mock.partial_mode = mode;
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &mock.plan, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED && receipt.write_failed);
    assert(memcmp(original, mock.bytes, sizeof(original)) != 0);
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED);
    if (mode == 2) assert(mock.writes == 1); // Field still looks original.
}

static void test_reported_success_with_corruption(void) {
    ByteMock mock = make_bytes();
    mock.corrupt_after_write_at = 1;
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &mock.plan, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED && receipt.span_uncertain);
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
}

static void test_late_mutation_after_restore_write(bool cpu_field) {
    ByteMock mock = make_bytes();
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &mock.plan, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_APPLY_VERIFIED);
    mock.late_mutation_after_writes = mock.writes + (int)receipt.count;
    mock.late_mutation_address = cpu_field ? mock.plan.pending_ast_address
                                           : mock.plan.code_address;
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(mock.mutated_at_final_identity);
    assert(receipt.state == EG_UNCERTAIN_RETAINED);
    assert(memcmp(original, mock.bytes, sizeof(original)) != 0);
}

static void test_stale_thread_cpu_binding_is_rejected(void) {
    ByteMock mock = make_bytes();
    EGLayoutOffsets layout = make_layout(true);
    EGPlan built = {0};
    // The recorded CPU still reports this thread as active, but the thread
    // has moved to another cpuData before the plan is constructed.
    mock.stale_thread_cpu_binding = true;
    assert(!eg_build_plan(&built, &layout, mock.plan.thread,
                          mock.plan.cpu_data, mock.plan.guard_code,
                          &byte_ops, &mock));
    assert_empty_plan(&built);
    assert(mock.writes == 0);

    // Capture and Apply each recheck the pair. A migration after Capture
    // must reject without touching the old CPU or thread fields.
    mock = make_bytes();
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &mock.plan, &byte_ops, &mock) == EG_CAPTURE_READY);
    mock.stale_thread_cpu_binding = true;
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_REJECTED_CLEAN);
    assert(receipt.state == EG_EMPTY && mock.writes == 0);

    // Migration after Apply cannot authorize Restore against stale cpuData.
    mock = make_bytes();
    memset(&receipt, 0, sizeof(receipt));
    assert(eg_capture(&receipt, &mock.plan, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_APPLY_VERIFIED);
    int writes_before_restore = mock.writes;
    mock.stale_thread_cpu_binding = true;
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED &&
           mock.writes == writes_before_restore);
}

static void test_span_overflow(void) {
    EGPlan boundary = make_bytes().plan;
    boundary.code_address = UINT64_MAX - (EG_WRITE_SPAN_SIZE - 1);
    boundary.reason_address = boundary.code_address - 8;
    boundary.type_address = boundary.code_address - 4;
    assert(eg_addresses_valid(&boundary));
    for (int field = 0; field < 5; field++) {
        ByteMock mock = make_bytes();
        EGPlan plan = mock.plan;
        uint64_t bad = field == 0 ? UINT64_MAX - 15 : UINT64_MAX - 7;
        switch (field) {
            case 0: plan.code_address = bad; break;
            case 1: plan.reason_address = bad; break;
            case 2: plan.type_address = bad; break;
            case 3: plan.ast_address = bad; break;
            default: plan.pending_ast_address = bad; break;
        }
        assert(!eg_addresses_valid(&plan));
        EGReceipt receipt = {0};
        assert(eg_capture(&receipt, &plan, &byte_ops, &mock) == EG_REJECTED_CLEAN);
        assert(mock.reads == 0 && mock.writes == 0 && receipt.state == EG_EMPTY);
    }
}

// Exercise the same offsets selected by offsets_init(), supplied by the
// compiled source-path matrix. The byte array models real field distances
// and overlapping 32-byte DarkSword spans, not a toy compact layout.
static void test_source_layout(bool modern, uint32_t legacy, uint32_t code,
                               uint32_t reason, uint32_t type, uint32_t ast,
                               bool use_cpu) {
    ByteMock mock = {0};
    mock.plan.thread = BYTE_BASE;
    mock.plan.tro = UINT64_C(0x5000);
    mock.plan.ctid = 43;
    mock.plan.cpu_data = use_cpu ? UINT64_C(0x800) : 0;
    mock.plan.modern_layout = modern;
    mock.plan.guard_code = UINT64_C(0x1234567890abcdef);
    EGLayoutOffsets layout = {
        .modern_layout = modern,
        .code_offset = modern ? code : legacy,
        .reason_offset = modern ? reason : 0,
        .type_offset = modern ? type : 0,
        .ast_offset = ast,
        .pending_ast_offset = use_cpu ? 0x4c : 0
    };
    mock.plan.code_address = mock.plan.thread + layout.code_offset;
    mock.plan.reason_address = modern ? mock.plan.thread + reason : 0;
    mock.plan.type_address = modern ? mock.plan.thread + type : 0;
    mock.plan.ast_address = mock.plan.thread + ast;
    mock.plan.pending_ast_address = use_cpu ? mock.plan.cpu_data + 0x4c : 0;
    for (size_t i = 0; i < sizeof(mock.bytes); i++) {
        mock.bytes[i] = (uint8_t)(i ^ 0x5a);
    }
    if (modern) {
        assert(byte_range(mock.plan.reason_address, EG_WRITE_SPAN_SIZE));
        assert(byte_range(mock.plan.type_address, EG_WRITE_SPAN_SIZE));
        put32(&mock, mock.plan.reason_address, 5);
        put32(&mock, mock.plan.type_address, 7);
    }
    assert(byte_range(mock.plan.code_address, EG_WRITE_SPAN_SIZE));
    assert(byte_range(mock.plan.ast_address, EG_WRITE_SPAN_SIZE));
    put64(&mock, mock.plan.code_address, 0);
    put32(&mock, mock.plan.ast_address, 0x40);
    if (use_cpu) put32(&mock, mock.plan.pending_ast_address, 0x80);

    EGPlan built = {0};
    bool expected_valid = !modern ||
        (code >= 8 && reason == code - 8 && type == code - 4);
    bool accepted = eg_build_plan(&built, &layout, mock.plan.thread,
                                  mock.plan.cpu_data, mock.plan.guard_code,
                                  &byte_ops, &mock);
    assert(accepted == expected_valid);
    if (!accepted) {
        assert(mock.writes == 0);
        EGReceipt rejected = {0};
        assert(eg_capture(&rejected, &mock.plan, &byte_ops, &mock) == EG_REJECTED_CLEAN);
        assert(mock.writes == 0);
        return;
    }

    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &built, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_APPLY_VERIFIED);
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_RESTORE_VERIFIED);
    assert(memcmp(original, mock.bytes, sizeof(original)) == 0);

    // A failed 32-byte transport after a partial mutation must never be
    // promoted to a clean restoration merely because the field looks valid.
    mock = (ByteMock){0};
    mock.plan = built;
    memcpy(mock.bytes, original, sizeof(original));
    mock.fail_write_at = 1;
    mock.partial_mode = 1;
    memset(&receipt, 0, sizeof(receipt));
    assert(eg_capture(&receipt, &built, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_UNCERTAIN);
    assert(receipt.state == EG_UNCERTAIN_RETAINED);
}

int main(int argc, char **argv) {
    if (argc == 8) {
        test_source_layout(strtoul(argv[1], NULL, 0) != 0,
                           (uint32_t)strtoul(argv[2], NULL, 0),
                           (uint32_t)strtoul(argv[3], NULL, 0),
                           (uint32_t)strtoul(argv[4], NULL, 0),
                           (uint32_t)strtoul(argv[5], NULL, 0),
                           (uint32_t)strtoul(argv[6], NULL, 0),
                           strtoul(argv[7], NULL, 0) != 0);
        return 0;
    }
    assert(argc == 1);
    test_modern_overlap();
    test_plan_constructor_rejections();
    test_legacy_constructor();
    test_partial_transport(1);
    test_partial_transport(2);
    test_reported_success_with_corruption();
    test_late_mutation_after_restore_write(false);
    test_late_mutation_after_restore_write(true);
    test_stale_thread_cpu_binding_is_rejected();
    test_span_overflow();
    puts("PASS: modern/legacy plan builder, identity, overlapping spans, partial writes and overflow");
    return 0;
}
