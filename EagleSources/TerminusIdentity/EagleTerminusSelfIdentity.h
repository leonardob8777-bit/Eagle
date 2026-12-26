#ifndef EAGLE_TERMINUS_SELF_IDENTITY_H
#define EAGLE_TERMINUS_SELF_IDENTITY_H

#include "EagleTerminusSelfIdentityCore.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Reads the running process's exact 24B156 Terminus proc/task identity.
/// This is a read-only identity proof, not VFS, sandbox or full Prepare.
/// The native lease prevents concurrent Terminus teardown. A failure returns
/// zero addresses and a stable status/stage for the caller's report.
EagleTerminusSelfIdentityProof EagleTerminusReadOwnProcTask(void);

#ifdef __cplusplus
}
#endif

#endif
