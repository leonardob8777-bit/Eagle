# Prepare diagnostic attempt boundary (2026-12-14)

The native Prepare worker can return before the diagnostic buffer's 50 ms
delivery timer fires. Previously, the late progress batch could replace the
completed 100% state, or the initial 0% state of a subsequent attempt. The
production callback and buffer were exercised in a deterministic failing
fixture before the change.

`EaglePrepareDiagnosticBuffer.takePending()` now takes pending lines and
invalidates the prior timer. The Prepare completion callback drains the final
batch before publishing success or failure. `EagleAccessManager.installPrepareAttempt`
also sends any remaining lines to the existing history/logger before its
normal visible-log reset. The manager applies buffered progress only while
`dsrunning` is true. A new attempt can still receive its own native progress
through the same callback.

Validation: the diagnostic fixture passed after the change, including a timer
from an earlier attempt, preserved lines, synchronous completion, completed
progress, retry progress,
concurrent producers, and the existing 400-line/8192-character limits. The
Prepare cleanup fixture passed all default scenarios and its build without
RemoteCall. The DarkSword identity/reset and native lease fixtures passed. The
Core Debug and Release arm64 module checks passed. These are source and host
tests; they do not exercise a physical iPhone, Prepare, or effects on iOS 26.

The change does not alter DarkSword sockets, kernel primitives, RemoteCall
ownership, compatibility admission, or iOS safeguards. Callbacks emitted by a
native helper after a new attempt has already installed the global C callback
cannot be distinguished at this Swift buffer boundary; native worker lifetime
remains a separate device-level validation concern.
