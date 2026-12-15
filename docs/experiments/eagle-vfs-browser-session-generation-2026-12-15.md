# File browser VFS session generation

## Problem reproduced

At source baseline `c1473a1b`, `FileView.load()` and `EagleDirectoryStore.load()`
captured an engine and `isVFSReady` before placing work on the browser queue.
The native operation lease prevented an active VFS read from overlapping
Prepare, but it did not invalidate a queued read after Prepare finished. A
host fixture using the production browser worker and directory listing route
captured a ready snapshot in session 1, held the queue, changed the simulated
global session to 2, and then released the queue. The old snapshot read
`/session-2` (`RED: queued old snapshot read from the new global session after
Prepare`). No device or kernel operation was involved.

## Boundary

The native lease now exposes the current Prepare generation only when its
transport is safe and no Prepare is active. Generation zero is valid before
the first admitted Prepare. The browser captures that generation on the main
actor with its engine and readiness. Each VFS listing, file read, size query
and chunk read compares the captured generation and reserves an operation
under the lease's single mutex. If Prepare was admitted, remains active, or
has finished in a new generation, the native call is skipped.

The browser keeps the outer reservation until its selected engine returns.
The existing DarkSword adapter also takes its ordinary native lease, so these
two balanced reservations hold the same operation counter. A Prepare attempt
cannot enter between validation and native read. Chunked exports revalidate
for every chunk; a rejected chunk causes the existing reader to remove its
partial temporary copy. Sandbox reads do not enter this VFS path.

The production snapshot is marked VFS-ready only when the native generation
can be captured. The optional injected reservation in the Swift snapshot
supports isolated host fixtures; `EagleAccessManager` always supplies the
native reservation for a ready production snapshot. Engine selection,
compatibility admission, DarkSword entry, callbacks and iOS mechanisms are
unchanged. The current full Prepare registry selects only DarkSword; the A18
lab is a kernel-stage route without full VFS access. Future full VFS engines
can use the same browser reservation without implementing a new protocol.

## Verification and limits

- `verify_eagle_native_remote_lease.py` checks generation zero, stale and busy
  rejection, aborted Prepare invalidation and balanced nested reservations.
- `verify_directory_listing_source.py` queues an old snapshot across a
  simulated Prepare and checks stale, busy, current and not-ready listing
  results with a simulated global session.
- `verify_file_content_access.py` checks accepted content reads and export,
  stale, busy and cancelled reads, cleanup and balanced reservations.
- Existing directory-store, VFS adapter and Prepare-cleanup fixtures retain
  their prior behavior.
- The strict Core module, file-reader and file-manager-access gates pass. The
  unsigned Release build for generic iOS produced an arm64e Eagle executable.

This cut protects native VFS calls made by a queued file browser read. A
preview already read before Prepare may still be published afterward, and
`FileView.save()` currently writes through the live route without holding the
snapshot generation. That UI/Save boundary requires a separate fix before
calling the file viewer fully session-safe. Direct VFS clients outside the
browser are also outside this specific boundary. No physical-device Prepare,
file preview, export or Save was verified here; no iOS 26 support claim follows
from these host fixtures or an unsigned build.
