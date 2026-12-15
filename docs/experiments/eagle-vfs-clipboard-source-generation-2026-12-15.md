# VFS clipboard source generation, 2026-12-15

## Finding

The Directory Replace gate bound its target row to the listing and Prepare
generation, but the clipboard retained only the source path. A source copied
from VFS in session 1 could remain in the clipboard after Prepare session 2.
Replacing a fresh target could then read the same source path under the new
session. A destination-only lease cannot distinguish those bytes.

## Change

VFS Copy now captures the row's native generation reservation after checking
its publication ID and current session. The clipboard stores that reservation
with the source item as one published selection. It does not retain the engine
or an active operation. A source copied in sandbox or hybrid read mode is
marked as local and keeps the existing no-native-lease behavior.

During VFS Replace, Eagle holds the target row's generation reservation and,
for a VFS source, acquires its copied reservation before the synchronous
overwrite. The two reservations are balanced and Prepare cannot enter between
source validation and write. If the source came from an earlier Prepare,
the source reservation fails and no overwrite occurs. A stale VFS Copy menu
also fails and asks for a fresh copy. SBX Paste and local Replace keep their
existing copy route, but if the clipboard source came from VFS they now hold
that source reservation across path planning, copying and immutable-flag
preparation. A stale VFS source therefore fails before the destination is
touched. A source copied in SBX or hybrid read mode still takes no native
lease on these local routes.

## Verification and limits

`verify_file_clipboard_session.py` compiles the production clipboard with
injected native callbacks. It checks a current source and destination held
together, a session-1 source rejected under a session-2 target, busy rejection,
balanced begin/end calls and a sandbox source that needs no native lease.
`verify_directory_store.py` checks current/stale VFS source capture,
same-path publication refresh, Prepare invalidation, SBX bypass and the
context-menu's early row capture. No kernel operation is executed by these
fixtures. `verify_file_clipboard_actions.py` runs the production Paste and
Replace handlers with simulated I/O: stale VFS source blocks SBX Paste, SBX
Replace and VFS Replace, current VFS source holds its lease during copy, and
a sandbox source retains the local route. The combined app Release build and
physical behavior are separate gates.

This binds the native session, not the filesystem identity of the source path
or its bytes within one session. Another process may still replace a file at
that path. A large local copy from a VFS source holds the native reservation
until copying ends, which can delay Prepare; device latency is unmeasured.
No iOS 26 device effect is claimed.
