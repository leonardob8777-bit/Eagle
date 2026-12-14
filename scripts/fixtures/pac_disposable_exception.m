// Disposable macOS Mach exception fixture. Never link into the Eagle target.
#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdint.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

#import "exc.h"
#import "EaglePACStateCandidate.h"

static mach_port_t exception_port = MACH_PORT_NULL;
static _Atomic int worker_stage = 0;
static _Atomic uintptr_t continuation_pc = 0;

typedef struct {
    excmsg original_message;
    mach_port_t reply_right;
    mach_port_t receive_port;
    bool reply_pending;
} ExceptionReceipt;

static void fail(const char *reason) {
    fprintf(stderr, "FAIL %s\n", reason);
    fflush(stderr);
    _Exit(1);
}

static void *worker_main(void *arg) {
    (void)arg;
    kern_return_t kr = thread_set_exception_ports(pthread_mach_thread_np(pthread_self()),
        EXC_MASK_BREAKPOINT | EXC_MASK_BAD_INSTRUCTION, exception_port,
        EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
    if (kr != KERN_SUCCESS) fail("thread_set_exception_ports");

    // The local label is a controlled continuation for this disposable process.
    // It is not an alternative recovery address for a SpringBoard PAC failure.
    atomic_store(&continuation_pc, (uintptr_t)&&after_trap);
    atomic_store(&worker_stage, 1);
    __asm__ volatile("brk #0x1");
after_trap:
    atomic_store(&worker_stage, 2);
    return NULL;
}

static void check_send_once(mach_port_t name) {
    mach_port_type_t type = 0;
    if (mach_port_type(mach_task_self(), name, &type) != KERN_SUCCESS ||
        !(type & MACH_PORT_TYPE_SEND_ONCE)) fail("reply right was lost");
    mach_port_urefs_t refs = 0;
    if (mach_port_get_refs(mach_task_self(), name, MACH_PORT_RIGHT_SEND_ONCE, &refs) != KERN_SUCCESS ||
        refs != 1) fail("reply right count is not one");
}

typedef struct {
    unsigned calls;
    unsigned fail_on;
} SignFault;

// A fault injector, not an arm64e signer or a copy of RemoteCall.signState.
static uint64_t sign_address(void *opaque, uint64_t address,
                             uint64_t discriminator) {
    SignFault *fault = opaque;
    fault->calls++;
    if (fault->calls == fault->fail_on)
        return fault->calls == 1 ? 0 : UINT64_MAX;
    return address ^ discriminator ^ UINT64_C(0x8000000000000000);
}

static bool simulate_sign_failure(const char *stage,
    const arm_thread_state64_internal *original, uintptr_t destination,
    EaglePACStateCandidate *candidate) {
    SignFault fault = {.fail_on = !strcmp(stage, "pc") ? 1u : 2u};
    EaglePACStateCandidate current = {
        .flags = original->__flags, .pc = original->__pc, .lr = original->__lr,
    };
    bool ready = eagle_pac_make_state_candidate(&current, candidate,
        destination, destination, 0x10, 0x20, 0, sign_address, &fault);
    if (ready || fault.calls != fault.fail_on) fail("fault stage not reached");
    return ready;
}

int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "pc") && strcmp(argv[1], "lr")))
        fail("expected pc or lr failure mode");

    exception_port = createexcport(); // Real Eagle exc.m implementation.
    if (exception_port == MACH_PORT_NULL) fail("createexcport");

    pthread_t worker;
    if (pthread_create(&worker, NULL, worker_main, NULL) != 0) fail("pthread_create");

    excmsg message = {0};
    if (!waitexc(exception_port, &message, 5000, false)) fail("waitexc timed out");
    if (message.Head.msgh_size != offsetof(excmsg, padding) ||
        message.Head.msgh_id != 2406 ||
        message.flavor != ARM_THREAD_STATE64 ||
        message.old_stateCnt != ARM_THREAD_STATE64_COUNT ||
        (message.exception != EXC_BREAKPOINT && message.exception != EXC_BAD_INSTRUCTION)) {
        fprintf(stderr, "layout size=%u expected=%zu id=%d flavor=%u count=%u expected=%u exception=%u codeCnt=%u bits=0x%x\n",
            message.Head.msgh_size, sizeof(excmsg), message.Head.msgh_id,
            message.flavor, message.old_stateCnt, ARM_THREAD_STATE64_COUNT,
            message.exception, message.codeCnt, message.Head.msgh_bits);
        fail("unexpected Mach exception message layout");
    }

    ExceptionReceipt receipt = {
        .original_message = message,
        .reply_right = message.Head.msgh_remote_port,
        .receive_port = exception_port,
        .reply_pending = true,
    };
    if (receipt.reply_right == MACH_PORT_NULL ||
        receipt.receive_port != exception_port || atomic_load(&worker_stage) != 1)
        fail("worker was not suspended at the exception");
    check_send_once(receipt.reply_right);

    EaglePACStateCandidate candidate = {.flags = 0xA5u, .pc = 0x333u, .lr = 0x444u};
    uintptr_t known_continuation = atomic_load(&continuation_pc);
    if (!known_continuation) fail("missing controlled continuation");

    // Inject a PC or LR signing failure *after receipt*. The staging helper
    // must preserve its output even when PC succeeded but LR failed.
    bool signing_succeeded = simulate_sign_failure(argv[1],
        &receipt.original_message.threadState, known_continuation, &candidate);
    if (signing_succeeded ||
        candidate.flags != 0xA5u || candidate.pc != 0x333u ||
        candidate.lr != 0x444u ||
        memcmp(&message, &receipt.original_message, sizeof(message)))
        fail("failed signing published a partial state");
    if (atomic_load(&worker_stage) != 1) fail("worker resumed before reply");
    if (!receipt.reply_pending) fail("receipt lost pending reply");
    check_send_once(receipt.reply_right);

    // Roll back this local test to a known safe continuation. Replaying the
    // original PC would repeat BRK. This says nothing about a signed iOS trap.
    arm_thread_state64_internal rollback = receipt.original_message.threadState;
    rollback.__pc = known_continuation;

    // Exercise the real sender's local failure path with a disposable copy.
    // The invalid destination cannot consume the owned send-once right.
    excmsg invalid_destination = receipt.original_message;
    invalid_destination.Head.msgh_remote_port = MACH_PORT_NULL;
    if (statereply(&invalid_destination, &rollback))
        fail("invalid destination unexpectedly sent a reply");
    if (atomic_load(&worker_stage) != 1 || !receipt.reply_pending ||
        memcmp(&message, &receipt.original_message, sizeof(message)))
        fail("local send failure lost the pending exception");
    check_send_once(receipt.reply_right);

    if (!statereply(&message, &rollback)) fail("statereply failed");
    receipt.reply_pending = false;
    if (memcmp(&message, &receipt.original_message, sizeof(message)))
        fail("reply mutated retained exception message");
    mach_port_type_t post_type = 0;
    if (mach_port_type(mach_task_self(), receipt.reply_right, &post_type) == KERN_SUCCESS &&
        (post_type & MACH_PORT_TYPE_SEND_ONCE)) fail("send-once right survived MOVE_SEND_ONCE");
    if (statereply(&message, &rollback)) fail("send-once right allowed duplicate reply");

    if (pthread_join(worker, NULL) != 0 || atomic_load(&worker_stage) != 2)
        fail("worker did not resume at controlled continuation");
    printf("PASS %s: atomic PAC candidate rejected, excmsg/send-once retained, replied once\n", argv[1]);
    return 0;
}
