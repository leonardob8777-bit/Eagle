# Directory Replace publication token, 2026-12-15

## Finding

The earlier Replace gate checked the target row against the current
`shownitems` and then reserved the current listing's VFS generation. A context
menu created for an older listing could remain open after Prepare and a
refresh. If the same path reappeared, the old menu's row matched the new list
and could write under the new session. The native gate would protect the
write from concurrent Prepare but not reject the stale user selection.

## Change

The context menu captures `EagleDirectoryNativeRow` when its view is built.
That value contains the target item, listing publication ID and native
snapshot. `EagleDirectoryStore.withDisplayedVFSWrite` now requires the exact
publication ID and visible item and holds the captured snapshot's generation
reservation for the whole synchronous overwrite. A stale or missing row
fails and reloads the listing. Sandbox-only Replace still follows its existing
local file path. The APFS permission sheets share the row type but retain
their separate readiness checks.

## Verification and limits

`verify_directory_store.py` checks a current Replace, a pending refresh, a
new listing containing the same target path, a new native Prepare generation,
and balanced reservations. Its source check pins the menu's early row capture
and the target path used by the VFS writer. It passed after the change; the
new source check fails on the prior context menu that only passed `entry`.
File-content bindings passed separately. These are host fixtures and do not
execute a kernel write or demonstrate physical Restore.

The clipboard currently stores a source item/path without the generation in
which it was copied. This target-row change does not prove the source is the
same file after Prepare or protect against path replacement within one
generation. A separate source-identity review is required before claiming
that every Replace scenario is session-safe.
