#include "fixtures/EagleGuardSessionCandidate.h"
#include "fixtures/EagleGuardSessionSetCandidate.h"
#include <assert.h>
#include <stdio.h>

// Reuse the byte-accurate 32-byte writer, identity, CPU and late-mutation
// fixture rather than building a second model of the receipt transport.
#define main guard_byte_memory_fixture_main
#include "verify_guard_byte_memory.c"
#undef main

static void start_attached(EGSession *session, uint64_t native_session_id,
                           uint64_t thread) {
    assert(egs_reserve(session, native_session_id, thread));
    assert(egs_record_handler(session, native_session_id, thread,
                              EGS_HANDLER_ATTACHED));
}

static void test_modern_cycle_and_stale_owner(void) {
    ByteMock mock = make_bytes();
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGSession session = {0};
    assert(egs_can_teardown(&session));
    start_attached(&session, 101, mock.plan.thread);
    assert(egs_inject(&session, 101, &mock.plan, &byte_ops, &mock) ==
           EGS_APPLIED_VERIFIED);
    assert(session.receipt.state == EG_APPLIED);
    int writes = mock.writes;
    assert(egs_inject(&session, 101, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(egs_inject(&session, 102, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(egs_restore(&session, 102, mock.plan.thread, &byte_ops, &mock) ==
           EGS_BLOCKED);
    assert(mock.writes == writes && !egs_can_teardown(&session));
    assert(egs_restore(&session, 101, mock.plan.thread, &byte_ops, &mock) ==
           EGS_RESTORED_VERIFIED);
    assert(memcmp(original, mock.bytes, sizeof(original)) == 0);
    assert(!egs_can_teardown(&session)); // Handler still attached.
    assert(!egs_release_after_detach(&session, 101, mock.plan.thread, false));
    assert(!egs_release_after_detach(&session, 102, mock.plan.thread, true));
    assert(egs_release_after_detach(&session, 101, mock.plan.thread, true));
    assert(egs_can_teardown(&session));

    // A verified old session can reuse storage, but a stale token cannot.
    mock = make_bytes();
    start_attached(&session, 103, mock.plan.thread);
    assert(egs_inject(&session, 101, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(egs_inject(&session, 103, &mock.plan, &byte_ops, &mock) ==
           EGS_APPLIED_VERIFIED);
    assert(egs_restore(&session, 103, mock.plan.thread, &byte_ops, &mock) ==
           EGS_RESTORED_VERIFIED);
    assert(egs_release_after_detach(&session, 103, mock.plan.thread, true));
    assert(egs_can_teardown(&session));
}

static void test_ios16_cpu_cycle(void) {
    ByteMock mock = make_bytes();
    mock.plan.modern_layout = false;
    mock.plan.reason_address = 0;
    mock.plan.type_address = 0;
    uint8_t original[BYTE_COUNT];
    memcpy(original, mock.bytes, sizeof(original));
    EGSession session = {0};
    start_attached(&session, 201, mock.plan.thread);
    assert(egs_inject(&session, 201, &mock.plan, &byte_ops, &mock) ==
           EGS_APPLIED_VERIFIED);
    assert(session.receipt.count == 3);
    assert(get_value(&mock, mock.plan.pending_ast_address, 4) & EG_AST_GUARD);
    assert(egs_restore(&session, 201, mock.plan.thread, &byte_ops, &mock) ==
           EGS_RESTORED_VERIFIED);
    assert(memcmp(original, mock.bytes, sizeof(original)) == 0);
    assert(egs_release_after_detach(&session, 201, mock.plan.thread, true));
    assert(egs_can_teardown(&session));
}

static void test_clean_rejection_still_owns_handler(void) {
    ByteMock mock = make_bytes();
    mock.mismatch_cpu = true;
    EGSession session = {0};
    start_attached(&session, 301, mock.plan.thread);
    assert(egs_inject(&session, 301, &mock.plan, &byte_ops, &mock) ==
           EGS_CLEAN_REJECTED);
    assert(mock.writes == 0 && session.receipt.state == EG_EMPTY);
    assert(egs_inject(&session, 301, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(egs_restore(&session, 301, mock.plan.thread, &byte_ops, &mock) ==
           EGS_BLOCKED);
    assert(!egs_can_teardown(&session));
    assert(egs_release_after_detach(&session, 301, mock.plan.thread, true));
    assert(egs_can_teardown(&session));
}

static void test_partial_write_quarantines_and_retains(void) {
    ByteMock mock = make_bytes();
    mock.fail_write_at = 1;
    mock.partial_mode = 1;
    EGSession session = {0};
    start_attached(&session, 401, mock.plan.thread);
    assert(egs_inject(&session, 401, &mock.plan, &byte_ops, &mock) == EGS_UNCERTAIN);
    assert(session.guard_uncertain && session.receipt.state == EG_UNCERTAIN_RETAINED);
    int writes = mock.writes;
    assert(egs_inject(&session, 401, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(!egs_record_handler(&session, 402, mock.plan.thread,
                               EGS_HANDLER_ATTACHED));
    assert(mock.writes == writes && !egs_can_teardown(&session));
    assert(!egs_release_after_detach(&session, 401, mock.plan.thread, true));
    assert(egs_restore(&session, 401, mock.plan.thread, &byte_ops, &mock) ==
           EGS_UNCERTAIN);
    assert(session.native_session_id == 401 &&
           session.receipt.state == EG_UNCERTAIN_RETAINED);
    assert(!egs_release_after_detach(&session, 401, mock.plan.thread, true));
}

static void test_late_restore_mutation_quarantines(void) {
    ByteMock mock = make_bytes();
    EGSession session = {0};
    start_attached(&session, 501, mock.plan.thread);
    assert(egs_inject(&session, 501, &mock.plan, &byte_ops, &mock) ==
           EGS_APPLIED_VERIFIED);
    mock.late_mutation_after_writes = mock.writes + (int)session.receipt.count;
    mock.late_mutation_address = mock.plan.pending_ast_address;
    assert(egs_restore(&session, 501, mock.plan.thread, &byte_ops, &mock) ==
           EGS_UNCERTAIN);
    assert(mock.mutated_at_final_identity && session.guard_uncertain);
    assert(session.receipt.state == EG_UNCERTAIN_RETAINED);
    assert(!egs_release_after_detach(&session, 501, mock.plan.thread, true));
    assert(!egs_can_teardown(&session));
}

static void test_unknown_handler_blocks_until_verified_detach(void) {
    ByteMock mock = make_bytes();
    EGSession session = {0};
    assert(egs_reserve(&session, 601, mock.plan.thread));
    assert(egs_record_handler(&session, 601, mock.plan.thread,
                              EGS_HANDLER_UNKNOWN));
    assert(session.handler_uncertain);
    assert(egs_inject(&session, 601, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(mock.reads == 0 && mock.writes == 0);
    assert(!egs_can_teardown(&session));
    assert(!egs_release_after_detach(&session, 601, mock.plan.thread, false));
    assert(egs_release_after_detach(&session, 601, mock.plan.thread, true));
    assert(egs_can_teardown(&session));
}

static void test_reservation_precedes_handler_setup(void) {
    ByteMock mock = make_bytes();
    EGSession session = {0};
    assert(egs_reserve(&session, 701, mock.plan.thread));
    assert(!egs_can_teardown(&session));
    assert(!egs_reserve(&session, 702, mock.plan.thread));
    assert(egs_inject(&session, 701, &mock.plan, &byte_ops, &mock) == EGS_BLOCKED);
    assert(!egs_release_unattached(&session, 701, mock.plan.thread, false));
    assert(!egs_release_unattached(&session, 702, mock.plan.thread, true));
    assert(egs_release_unattached(&session, 701, mock.plan.thread, true));
    assert(egs_can_teardown(&session));
}

static void make_launchd_thread(ByteMock *mock, size_t index) {
    *mock = make_bytes();
    mock->plan.thread += index * UINT64_C(0x1000);
    mock->plan.tro += index * UINT64_C(0x1000);
    mock->plan.ctid += index;
}

static void test_ios16_launchd_eight_receipts(void) {
    EGSessionSet set = {0}; // Required before any session-set API call.
    ByteMock mocks[EGS_MAX_OWNED_THREADS];
    const uint64_t session_id = 801;
    assert(egs_set_can_teardown(&set));
    for (size_t i = 0; i < EGS_MAX_OWNED_THREADS; i++) {
        make_launchd_thread(&mocks[i], i);
        mocks[i].plan.modern_layout = false;
        mocks[i].plan.reason_address = 0;
        mocks[i].plan.type_address = 0;
        assert(egs_set_reserve(&set, session_id, mocks[i].plan.thread));
        assert(egs_set_record_handler(&set, session_id, mocks[i].plan.thread,
                                      EGS_HANDLER_ATTACHED));
        assert(egs_set_inject(&set, session_id, &mocks[i].plan,
                              &byte_ops, &mocks[i]) == EGS_APPLIED_VERIFIED);
        assert(get_value(&mocks[i], mocks[i].plan.pending_ast_address, 4) &
               EG_AST_GUARD);
    }
    ByteMock ninth;
    make_launchd_thread(&ninth, EGS_MAX_OWNED_THREADS);
    assert(!egs_set_reserve(&set, session_id, ninth.plan.thread));
    assert(!egs_set_can_teardown(&set));
    for (size_t i = 0; i < EGS_MAX_OWNED_THREADS; i++) {
        assert(egs_set_restore(&set, session_id, mocks[i].plan.thread,
                                &byte_ops, &mocks[i]) == EGS_RESTORED_VERIFIED);
        assert(egs_set_release_after_detach(&set, session_id,
                                             mocks[i].plan.thread, true));
        assert((get_value(&mocks[i], mocks[i].plan.pending_ast_address, 4) &
                EG_AST_GUARD) == 0);
    }
    assert(!egs_set_can_teardown(&set)); // Group identity remains until reconcile.
    assert(egs_set_reconcile(&set, session_id));
    assert(egs_set_can_teardown(&set));
}

static void test_group_quarantine_after_fifth_thread(void) {
    EGSessionSet set = {0}; // Required before any session-set API call.
    ByteMock mocks[6];
    const uint64_t session_id = 901;
    assert(egs_set_can_teardown(&set));
    for (size_t i = 0; i < 5; i++) {
        make_launchd_thread(&mocks[i], i);
        mocks[i].plan.modern_layout = false;
        mocks[i].plan.reason_address = 0;
        mocks[i].plan.type_address = 0;
        if (i == 4) {
            mocks[i].fail_write_at = 1;
            mocks[i].partial_mode = 1;
        }
        assert(egs_set_reserve(&set, session_id, mocks[i].plan.thread));
        assert(egs_set_record_handler(&set, session_id, mocks[i].plan.thread,
                                      EGS_HANDLER_ATTACHED));
        EGSResult result = egs_set_inject(&set, session_id, &mocks[i].plan,
                                          &byte_ops, &mocks[i]);
        assert(result == (i == 4 ? EGS_UNCERTAIN : EGS_APPLIED_VERIFIED));
    }
    assert(set.quarantined);
    make_launchd_thread(&mocks[5], 5);
    assert(!egs_set_reserve(&set, session_id, mocks[5].plan.thread));
    assert(egs_set_inject(&set, session_id, &mocks[5].plan,
                          &byte_ops, &mocks[5]) == EGS_BLOCKED);
    assert(mocks[5].writes == 0);
    for (size_t i = 0; i < 4; i++) {
        assert(egs_set_restore(&set, session_id, mocks[i].plan.thread,
                                &byte_ops, &mocks[i]) == EGS_RESTORED_VERIFIED);
        assert(egs_set_release_after_detach(&set, session_id,
                                             mocks[i].plan.thread, true));
    }
    assert(egs_set_restore(&set, session_id, mocks[4].plan.thread,
                            &byte_ops, &mocks[4]) == EGS_UNCERTAIN);
    assert(!egs_set_release_after_detach(&set, session_id,
                                          mocks[4].plan.thread, true));
    assert(!egs_set_reconcile(&set, session_id));
    assert(!egs_set_can_teardown(&set));
}

static void test_clean_rejection_blocks_new_candidate_until_detach(void) {
    EGSessionSet set = {0}; // Required before any session-set API call.
    ByteMock first = make_bytes();
    ByteMock second;
    make_launchd_thread(&second, 1);
    first.mismatch_cpu = true;
    assert(egs_set_can_teardown(&set));
    assert(egs_set_reserve(&set, 1001, first.plan.thread));
    assert(egs_set_record_handler(&set, 1001, first.plan.thread,
                                  EGS_HANDLER_ATTACHED));
    assert(egs_set_inject(&set, 1001, &first.plan,
                          &byte_ops, &first) == EGS_CLEAN_REJECTED);
    assert(!egs_set_reserve(&set, 1001, second.plan.thread));
    assert(egs_set_release_after_detach(&set, 1001, first.plan.thread, true));
    assert(egs_set_reserve(&set, 1001, second.plan.thread));
    assert(egs_set_release_unattached(&set, 1001, second.plan.thread, true));
    assert(egs_set_reconcile(&set, 1001));
    assert(egs_set_can_teardown(&set));
}

static void test_ios16_cpu_binding_migration_retains_owner(void) {
    EGSessionSet set = {0};
    ByteMock first = make_bytes();
    ByteMock second;
    make_launchd_thread(&second, 1);
    first.plan.modern_layout = second.plan.modern_layout = false;
    first.plan.reason_address = first.plan.type_address = 0;
    second.plan.reason_address = second.plan.type_address = 0;

    assert(egs_set_reserve(&set, 1101, first.plan.thread));
    assert(egs_set_record_handler(&set, 1101, first.plan.thread,
                                  EGS_HANDLER_ATTACHED));
    first.stale_thread_cpu_binding = true;
    assert(egs_set_inject(&set, 1101, &first.plan,
                          &byte_ops, &first) == EGS_CLEAN_REJECTED);
    assert(first.writes == 0 && !set.quarantined);
    assert(!egs_set_reserve(&set, 1101, second.plan.thread));
    assert(egs_set_release_after_detach(&set, 1101, first.plan.thread, true));

    assert(egs_set_reserve(&set, 1101, second.plan.thread));
    assert(egs_set_record_handler(&set, 1101, second.plan.thread,
                                  EGS_HANDLER_ATTACHED));
    assert(egs_set_inject(&set, 1101, &second.plan,
                          &byte_ops, &second) == EGS_APPLIED_VERIFIED);
    int writes_before_restore = second.writes;
    second.stale_thread_cpu_binding = true;
    assert(egs_set_restore(&set, 1101, second.plan.thread,
                            &byte_ops, &second) == EGS_UNCERTAIN);
    assert(set.quarantined && second.writes == writes_before_restore);
    assert(!egs_set_release_after_detach(&set, 1101, second.plan.thread, true));
    assert(!egs_set_reconcile(&set, 1101) && !egs_set_can_teardown(&set));
}

int main(void) {
    test_modern_cycle_and_stale_owner();
    test_ios16_cpu_cycle();
    test_clean_rejection_still_owns_handler();
    test_partial_write_quarantines_and_retains();
    test_late_restore_mutation_quarantines();
    test_unknown_handler_blocks_until_verified_detach();
    test_reservation_precedes_handler_setup();
    test_ios16_launchd_eight_receipts();
    test_group_quarantine_after_fifth_thread();
    test_clean_rejection_blocks_new_candidate_until_detach();
    test_ios16_cpu_binding_migration_retains_owner();
    puts("PASS: EXC_GUARD session owner, iOS16 eight threads, quarantine and handler lifetime");
    return 0;
}
