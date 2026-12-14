// Laboratory-only session owner for EagleGuardReceiptCandidate.h. This is not
// included by RemoteCall or the Eagle target. A caller must serialize access,
// initialize EGSession to {0}, and supply a nonzero native session identity.
// Boolean handler-detach evidence is supplied by the caller: this layer does
// not prove Mach handler state or stabilize a kernel thread/CPU.
#ifndef EAGLE_GUARD_SESSION_CANDIDATE_H
#define EAGLE_GUARD_SESSION_CANDIDATE_H

#include "../../EagleSources/kexploit/TaskRop/EagleGuardReceiptCandidate.h"

typedef enum {
    EGS_NO_HANDLER = 0,
    EGS_HANDLER_SETUP_PENDING,
    EGS_HANDLER_ATTACHED,
    EGS_HANDLER_UNKNOWN
} EGSHandler;

typedef enum {
    EGS_BLOCKED = 0,
    EGS_CLEAN_REJECTED,
    EGS_APPLIED_VERIFIED,
    EGS_RESTORED_VERIFIED,
    EGS_UNCERTAIN
} EGSResult;

typedef struct {
    EGReceipt receipt;
    uint64_t native_session_id;
    uint64_t owner_thread;
    EGSHandler handler;
    bool attempted;
    bool guard_uncertain;
    bool handler_uncertain;
} EGSession;

// Reserve before attempting Mach handler setup. A failed or interrupted setup
// still has a session owner until absence or detachment is independently
// verified; no unowned window exists between setup and guard injection.
static inline bool egs_reserve(EGSession *session,
                               uint64_t native_session_id, uint64_t thread) {
    if (!session || !native_session_id || !thread ||
        session->native_session_id || session->owner_thread ||
        session->handler != EGS_NO_HANDLER || session->attempted ||
        session->guard_uncertain || session->handler_uncertain ||
        (session->receipt.state != EG_EMPTY &&
         session->receipt.state != EG_RESTORED)) return false;
    session->native_session_id = native_session_id;
    session->owner_thread = thread;
    session->handler = EGS_HANDLER_SETUP_PENDING;
    return true;
}

// Record a handler which is known attached, or one whose installation may
// have occurred despite a failed call. An unknown handler blocks injection.
static inline bool egs_record_handler(EGSession *session,
                                      uint64_t native_session_id,
                                      uint64_t thread, EGSHandler handler) {
    if (!session || !native_session_id || !thread ||
        (handler != EGS_HANDLER_ATTACHED && handler != EGS_HANDLER_UNKNOWN) ||
        session->native_session_id != native_session_id ||
        session->owner_thread != thread ||
        session->handler != EGS_HANDLER_SETUP_PENDING ||
        session->attempted || session->guard_uncertain ||
        session->handler_uncertain) return false;
    session->handler = handler;
    session->handler_uncertain = handler == EGS_HANDLER_UNKNOWN;
    return true;
}

static inline bool egs_release_unattached(EGSession *session,
                                          uint64_t native_session_id,
                                          uint64_t thread,
                                          bool absence_verified) {
    if (!session || !absence_verified || !native_session_id ||
        session->native_session_id != native_session_id ||
        session->owner_thread != thread ||
        session->handler != EGS_HANDLER_SETUP_PENDING || session->attempted ||
        session->guard_uncertain || session->handler_uncertain ||
        (session->receipt.state != EG_EMPTY &&
         session->receipt.state != EG_RESTORED)) return false;
    session->native_session_id = 0;
    session->owner_thread = 0;
    session->handler = EGS_NO_HANDLER;
    return true;
}

// The first rejected attempt still consumes this handler attachment: even a
// clean guard rejection cannot justify scanning another candidate until the
// old handler is independently detached and verified.
static inline EGSResult egs_inject(EGSession *session,
                                   uint64_t native_session_id,
                                   const EGPlan *plan, const EGOps *ops,
                                   void *context) {
    if (!session || !plan || !native_session_id ||
        session->native_session_id != native_session_id ||
        session->owner_thread != plan->thread ||
        session->handler != EGS_HANDLER_ATTACHED ||
        session->attempted || session->guard_uncertain ||
        session->handler_uncertain ||
        (session->receipt.state != EG_EMPTY &&
         session->receipt.state != EG_RESTORED)) return EGS_BLOCKED;
    session->attempted = true;
    EGResult capture = eg_capture(&session->receipt, plan, ops, context);
    if (capture == EG_REJECTED_CLEAN) return EGS_CLEAN_REJECTED;
    if (capture != EG_CAPTURE_READY) {
        session->guard_uncertain = true;
        return EGS_UNCERTAIN;
    }
    EGResult apply = eg_apply(&session->receipt, ops, context);
    if (apply == EG_APPLY_VERIFIED) return EGS_APPLIED_VERIFIED;
    if (apply == EG_REJECTED_CLEAN) return EGS_CLEAN_REJECTED;
    session->guard_uncertain = true;
    return EGS_UNCERTAIN;
}

static inline EGSResult egs_restore(EGSession *session,
                                    uint64_t native_session_id,
                                    uint64_t thread, const EGOps *ops,
                                    void *context) {
    if (!session || !native_session_id ||
        session->native_session_id != native_session_id ||
        session->owner_thread != thread ||
        !session->attempted ||
        (session->receipt.state != EG_APPLIED &&
         session->receipt.state != EG_UNCERTAIN_RETAINED)) return EGS_BLOCKED;
    EGResult restored = eg_restore(&session->receipt, ops, context);
    if (restored == EG_RESTORE_VERIFIED) {
        session->guard_uncertain = false;
        return EGS_RESTORED_VERIFIED;
    }
    session->guard_uncertain = true;
    return EGS_UNCERTAIN;
}

// Only an independently verified handler detach can clear ownership. In
// particular, a clean guard rejection is not proof that handler setup was
// undone. A receipt with an uncertain mutation remains owned by this session.
static inline bool egs_release_after_detach(EGSession *session,
                                            uint64_t native_session_id,
                                            uint64_t thread,
                                            bool handler_detached_verified) {
    if (!session || !handler_detached_verified || !native_session_id ||
        session->native_session_id != native_session_id ||
        session->owner_thread != thread ||
        session->handler == EGS_NO_HANDLER || session->guard_uncertain ||
        (session->receipt.state != EG_EMPTY &&
         session->receipt.state != EG_RESTORED)) return false;
    session->native_session_id = 0;
    session->owner_thread = 0;
    session->handler = EGS_NO_HANDLER;
    session->attempted = false;
    session->handler_uncertain = false;
    return true;
}

static inline bool egs_can_teardown(const EGSession *session) {
    return session && !session->native_session_id && !session->owner_thread &&
        session->handler == EGS_NO_HANDLER && !session->attempted &&
        !session->guard_uncertain && !session->handler_uncertain &&
        (session->receipt.state == EG_EMPTY ||
         session->receipt.state == EG_RESTORED);
}

#endif
