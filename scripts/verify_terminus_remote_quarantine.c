#include "EagleNativeRemoteLease.h"

#include <assert.h>
#include <stdio.h>

int main(void) {
    static int session;
    assert(eagle_rc_lease_register_session(&session));
    assert(eagle_rc_lease_begin_operation());
    eagle_rc_lease_quarantine();
    eagle_rc_lease_end_operation();
    assert(!eagle_rc_lease_begin_operation());
    assert(eagle_rc_lease_try_prepare(NULL) == 0);
    assert(eagle_rc_lease_try_prepare(&session) == 0);
    eagle_rc_lease_finish_session(&session, true);
    assert(!eagle_rc_lease_begin_operation());
    puts("PASS: uncertain remote teardown blocks Prepare and native operations");
    return 0;
}
