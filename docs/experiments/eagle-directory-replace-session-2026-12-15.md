# Directory Replace bound to displayed VFS session

## Finding

`EagleDirectoryStore` captures a browser snapshot before its worker starts, but
the old store could publish that worker's rows after Prepare completed a new
native session. `DirectoryView.replace` then used a row retained by the UI
and called the live VFS overwrite route without tying it to the session that
produced the row. This could target the same path in the new session.

The host fixture reproduced the stale publication at baseline `4a6384a0`:
it blocked a directory worker after obtaining an old row, completed a
simulated Prepare, released the worker, and observed `Old VFS rows were
published after Prepare`. No kernel or device operation was used.

## Change

The store now keeps the VFS snapshot associated with the rows it publishes.
When a listing is delivered to the main actor, it reserves that snapshot's
native generation through publication; if Prepare changed or owns the session,
the store clears the rows and shows `VFS not ready.`. This applies to both
VFS and Hybrid modes because Hybrid's Replace writes through VFS even when
its listing reads through sandbox access.

`DirectoryView.replace` now asks the store to reserve the displayed row's
session through the entire synchronous VFS overwrite. A stale session, a
missing displayed row, an in-progress refresh, or a cancelled store fails
without calling the writer and triggers a directory reload. The SBX-only
route remains as before. The underlying VFS overwrite and its target checks
are unchanged.

## Verification and limits

`verify_directory_store.py` now checks the delayed callback, current-session
write, Prepare blocked during a write, a row absent from the listing, and a
refreshing or previous row rejected after a new Prepare. `verify_directory_listing_source`,
`verify_file_content_bindings`, `verify_file_manager_access`, and
`verify_file_permissions_bindings` pass. The Core Debug/Release module gate and
two unsigned Release arm64e app builds also pass; the second includes the final
refresh guard. The executable is Mach-O arm64e, includes `libxpf.dylib`, and
does not include `libgrabkernel2`.

The guard ties Replace to the native Prepare generation, not to an immutable
filesystem snapshot. An external process may still change a file at the same
path during a session; the existing overwrite checks remain responsible for
that case. This fixture does not prove physical Prepare or Replace.
