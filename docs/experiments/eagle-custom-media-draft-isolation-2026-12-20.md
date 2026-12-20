# Custom Media temporary draft isolation

The photo and movie importers previously saved their private copies directly
in the app's shared temporary directory. Orphan cleanup intentionally scans
at most 256 entries per pass. On a host fixture with 300 unrelated files
created before an abandoned `EagleMedia-<session>-<UUID>.img`, two consecutive
cleanup passes both returned zero and the abandoned file remained. The scan
always restarted at the beginning, so a crowded tmp directory could hide
old drafts from every pass.

New photo and movie drafts use the app-owned `tmp/EagleMediaDrafts` directory.
Its existing path must be a direct directory owned by the current user on the
same filesystem as tmp, without write permission for group or others; a
symlink or file is rejected. The importer still
scans old flat drafts best-effort for upgrade cleanup. It excludes the picker
source from both scans and keeps the existing bounded scan and removal limits.
The per-file copy, decoder limits, ownership checks, and final library store
are unchanged.

`verify_eagle_custom_media_photo_snapshot.py` confirms that a real photo/GIF
snapshot lands under the private directory, an abandoned draft is removed
despite 300 unrelated parent entries, and symlinked or group/other-writable
draft directories are rejected. `verify_eagle_custom_media_offset_video.py`
calls the movie transfer itself, checks that its file lands under the private
directory with matching bytes, and confirms its destructor removes the draft.
It also passes its source exclusion, partial-copy, video frame, and bounded cleanup cases. Existing
store, concurrency, Delete, and frame-package checks passed before the edit.

Older flat drafts beyond the shared tmp scan cap can still remain until iOS
purges tmp or a later pass reaches them. This change stops **new** photo and
movie drafts from accumulating behind unrelated shared tmp entries. Host tests
do not prove physical PhotosPicker handoff or device storage behavior.
