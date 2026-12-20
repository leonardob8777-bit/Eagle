# Custom Media frame draft isolation

Branch: `audit/eagle-frame-draft-isolation-20261220`, based on integration
`dc384961`. This change affects only temporary frame package placement and
cleanup. Dock and Island rendering, frame bytes, Apply and Restore are not
changed.

`EagleCustomMediaFrameDrafts.pruneOrphans` deliberately reads at most 256
entries and removes at most eight packages per call. The previous renderer
placed its new frame packages directly in shared app tmp. On a host fixture
with 600 unrelated tmp files and 40 stale frame directories, a package whose
name occurs after 256 unrelated entries in the same `readdir` order survived
20 consecutive cleanup calls. The fixture selects that position after
creating the files, so it does not assume filesystem directory order.

New renders place packages under `tmp/EagleFrameDrafts`. The directory is
created with mode `0700` and can be reused only when `lstat` confirms a direct
directory owned by the current user on the same filesystem, without group or
other write permission. A symlinked or group/other-writable directory causes
render preparation to fail. Each render first performs the old bounded scan
of shared tmp for legacy packages, then scans the private frame directory.
The existing package identity, per-frame ownership checks, deinit cleanup,
bounded sizes, and partial-write cleanup remain in use.

`verify_eagle_custom_media_frames.py` proves the shared-tmp starvation and
checks that an abandoned package in the private directory is removed despite
the crowded parent. It also renders a Dock package, checks its private path,
renders Island's 17 frames, checks current-session preservation, tests a
symlink and writable directory rejection, and confirms partial-write cleanup
in the new location. `verify_eagle_custom_media_offset_video.py`,
`verify_eagle_custom_media_delete_gate.py` and
`verify_eagle_custom_media_crossflow.py` pass after the change.

The old flat packages behind the shared-tmp scan cap remain best-effort
cleanup; iOS may purge them later. Host tests do not prove physical video
rendering, storage usage or cleanup on an iPhone. No IPA was generated.
