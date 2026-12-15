# File Manager APFS permission sheet generation, 2026-12-15

## Finding

Chmod and Chown sheets could remain open while Prepare replaced Eagle's native
session. Applying the sheet used only the retained path. The older callback
also called `EagleLocalFileAttributes.clearImmutableIfPossible` before any
session check; on iOS 16 this can change a local file flag. A later directory
refresh could display the same path again, so comparing only the row path
against the current list would silently bind an old sheet to the new session.
The File Manager's SBX mode still exposes APFS permissions even though it does
not require VFS readiness, so a VFS-only guard would remove that feature.

## Change

Each displayed row now carries its publication ID and the native generation
captured when that listing was shown. Chmod and Chown capture that row when the
context-menu view is built. Applying either sheet requires the same publication
ID, a visible row and a generation-bound native reservation. The readiness
capability on `EagleFilePermissionsAccess` checks DarkSword under its own
ordinary native lease. Inside the outer generation reservation, the UI checks
that capability before clearing the immutable flag or calling APFS. A stale,
busy, missing or unprepared session fails without either mutation and reloads
the listing. The native APFS adapters also guard their own operations, so icon
themes and the three-app screen do not depend on this UI check.

SBX mode keeps its list even when VFS is not ready. It can still use APFS
permissions when a native generation was captured and DarkSword is ready;
otherwise those context-menu actions are unavailable or fail cleanly. The VFS
Save and Replace methods retain their stricter VFS-readiness contract.

## Verification and limits

`verify_directory_store.py` exercises SBX with VFS readiness false and a
captured native generation, an old sheet across Prepare, a same-path refresh,
an absent native reservation and VFS mode. A simulated immutable clear and
permission write run only while the reservation is held. The permissions
fixture covers ready, busy and unprepared adapters, while the bindings gate
requires `clearImmutableIfPossible` to remain inside the generation guard and
after the readiness check. These are host fixtures, not physical APFS writes.

The operation still resolves a path in `getvnodefor` and checks it again with
`stat`; it does not pin the target identity and can follow a symbolic link.
Its `open(O_RDONLY)` can also block on a FIFO because it lacks `O_NONBLOCK`.
That native C path requires a separate audit. A Replace context menu retained
across a same-path refresh still needs its own publication token; this sheet
cut does not claim that Replace is fully safe. No device compatibility or
Apply/Restore behavior is established here.
