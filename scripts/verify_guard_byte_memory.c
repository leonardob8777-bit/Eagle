#include "../EagleSources/kexploit/TaskRop/EagleGuardReceiptCandidate.h"
#include <assert.h>
#include <stdio.h>

#define BYTE_BASE UINT64_C(0x100)
#define BYTE_COUNT 0x200

typedef struct {
    EGPlan plan;
    uint8_t bytes[BYTE_COUNT];
    int reads;
    int writes;
    int fail_write_at;
    int partial_mode;
    int corrupt_after_write_at;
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
    *tro = mock->plan.tro;
    *ctid = mock->plan.ctid;
    return true;
}

static bool byte_active(void *context, uint64_t cpu_data, uint64_t *thread) {
    ByteMock *mock = context;
    if (cpu_data != mock->plan.cpu_data) return false;
    *thread = mock->plan.thread;
    return true;
}

static const EGOps byte_ops = {
    .read32 = byte_read32, .read64 = byte_read64,
    .read_write_span = byte_span,
    .write32_compare = byte_write32, .write64_compare = byte_write64,
    .thread_identity = byte_identity, .cpu_active_thread = byte_active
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
        .thread = 0x4000, .tro = 0x5000, .ctid = 43,
        .cpu_data = 0x6000, .modern_layout = true,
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

static void test_modern_overlap(void) {
    ByteMock mock = make_bytes();
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGReceipt receipt = {0};
    assert(eg_capture(&receipt, &mock.plan, &byte_ops, &mock) == EG_CAPTURE_READY);
    assert(eg_apply(&receipt, &byte_ops, &mock) == EG_APPLY_VERIFIED);
    assert(get_value(&mock, mock.plan.reason_address, 4) == EG_OS_REASON_GUARD);
    assert(get_value(&mock, mock.plan.type_address, 4) == 0);
    assert(get_value(&mock, mock.plan.code_address, 8) == mock.plan.guard_code);
    assert(get_value(&mock, mock.plan.ast_address, 4) == (0x40 | EG_AST_GUARD));
    assert(get_value(&mock, mock.plan.pending_ast_address, 4) == (0x80 | EG_AST_GUARD));
    assert(eg_restore(&receipt, &byte_ops, &mock) == EG_RESTORE_VERIFIED);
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

static void test_span_overflow(void) {
    EGPlan boundary = make_bytes().plan;
    boundary.code_address = UINT64_MAX - (EG_WRITE_SPAN_SIZE - 1);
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

int main(void) {
    test_modern_overlap();
    test_partial_transport(1);
    test_partial_transport(2);
    test_reported_success_with_corruption();
    test_span_overflow();
    puts("PASS: modern code-8/code-4 overlapping spans, partial 32-byte writes and overflow");
    return 0;
}
