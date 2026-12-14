// Laboratory-only bounded owner for the iOS 16 launchd route, which can have
// eight injected threads at once. It is not included in the Eagle target.
// The caller must initialize EGSessionSet to {0} before first use and serialize
// every operation under the same native-session lease. Reading uninitialized
// slot/session fields is undefined behavior in C.
#ifndef EAGLE_GUARD_SESSION_SET_CANDIDATE_H
#define EAGLE_GUARD_SESSION_SET_CANDIDATE_H

#include "EagleGuardSessionCandidate.h"

#define EGS_MAX_OWNED_THREADS 8

typedef struct {
    EGSession slots[EGS_MAX_OWNED_THREADS];
    uint64_t native_session_id;
    bool quarantined;
} EGSessionSet;

static inline EGSession *egs_set_find(EGSessionSet *set,
                                      uint64_t native_session_id,
                                      uint64_t thread) {
    if (!set || !native_session_id || !thread ||
        set->native_session_id != native_session_id) return NULL;
    for (size_t i = 0; i < EGS_MAX_OWNED_THREADS; i++) {
        EGSession *slot = &set->slots[i];
        if (slot->native_session_id == native_session_id &&
            slot->owner_thread == thread) return slot;
    }
    return NULL;
}

static inline bool egs_set_all_released(const EGSessionSet *set) {
    if (!set) return false;
    for (size_t i = 0; i < EGS_MAX_OWNED_THREADS; i++) {
        if (!egs_can_teardown(&set->slots[i])) return false;
    }
    return true;
}

// A previous handler with an incomplete or cleanly rejected guard attempt
// must be detached before scanning a new candidate. Applied threads may be
// accumulated up to the existing launchd target of eight.
static inline bool egs_set_has_unresolved_handler(const EGSessionSet *set) {
    if (!set) return true;
    for (size_t i = 0; i < EGS_MAX_OWNED_THREADS; i++) {
        const EGSession *slot = &set->slots[i];
        if (slot->native_session_id && slot->handler != EGS_NO_HANDLER &&
            slot->receipt.state != EG_APPLIED) return true;
    }
    return false;
}

static inline bool egs_set_reserve(EGSessionSet *set,
                                   uint64_t native_session_id,
                                   uint64_t thread) {
    if (!set || !native_session_id || !thread || set->quarantined ||
        (set->native_session_id &&
         set->native_session_id != native_session_id) ||
        egs_set_find(set, native_session_id, thread) ||
        egs_set_has_unresolved_handler(set)) return false;
    if (!set->native_session_id && !egs_set_all_released(set)) return false;
    for (size_t i = 0; i < EGS_MAX_OWNED_THREADS; i++) {
        if (!egs_can_teardown(&set->slots[i])) continue;
        if (!egs_reserve(&set->slots[i], native_session_id, thread)) return false;
        set->native_session_id = native_session_id;
        return true;
    }
    return false;
}

static inline bool egs_set_record_handler(EGSessionSet *set,
                                           uint64_t native_session_id,
                                           uint64_t thread,
                                           EGSHandler handler) {
    EGSession *slot = egs_set_find(set, native_session_id, thread);
    if (!slot || !egs_record_handler(slot, native_session_id, thread, handler))
        return false;
    if (handler == EGS_HANDLER_UNKNOWN) set->quarantined = true;
    return true;
}

static inline EGSResult egs_set_inject(EGSessionSet *set,
                                       uint64_t native_session_id,
                                       const EGPlan *plan, const EGOps *ops,
                                       void *context) {
    if (!set || !plan || set->quarantined) return EGS_BLOCKED;
    EGSession *slot = egs_set_find(set, native_session_id, plan->thread);
    if (!slot) return EGS_BLOCKED;
    EGSResult result = egs_inject(slot, native_session_id, plan, ops, context);
    if (result == EGS_UNCERTAIN) set->quarantined = true;
    return result;
}

// Restoration remains admitted during quarantine, so previously applied
// receipts can be recovered without allowing any new injection.
static inline EGSResult egs_set_restore(EGSessionSet *set,
                                        uint64_t native_session_id,
                                        uint64_t thread, const EGOps *ops,
                                        void *context) {
    EGSession *slot = egs_set_find(set, native_session_id, thread);
    if (!slot) return EGS_BLOCKED;
    EGSResult result = egs_restore(slot, native_session_id, thread, ops, context);
    if (result == EGS_UNCERTAIN) set->quarantined = true;
    return result;
}

static inline bool egs_set_release_after_detach(EGSessionSet *set,
                                                 uint64_t native_session_id,
                                                 uint64_t thread,
                                                 bool detach_verified) {
    EGSession *slot = egs_set_find(set, native_session_id, thread);
    return slot && egs_release_after_detach(slot, native_session_id, thread,
                                             detach_verified);
}

static inline bool egs_set_release_unattached(EGSessionSet *set,
                                               uint64_t native_session_id,
                                               uint64_t thread,
                                               bool absence_verified) {
    EGSession *slot = egs_set_find(set, native_session_id, thread);
    return slot && egs_release_unattached(slot, native_session_id, thread,
                                           absence_verified);
}

// Only an explicit reconciliation after every per-thread receipt and handler
// is verified may release the entire native-session owner/quarantine.
static inline bool egs_set_reconcile(EGSessionSet *set,
                                     uint64_t native_session_id) {
    if (!set || !native_session_id ||
        set->native_session_id != native_session_id ||
        !egs_set_all_released(set)) return false;
    set->native_session_id = 0;
    set->quarantined = false;
    return true;
}

static inline bool egs_set_can_teardown(const EGSessionSet *set) {
    return set && !set->native_session_id && !set->quarantined &&
        egs_set_all_released(set);
}

#endif
