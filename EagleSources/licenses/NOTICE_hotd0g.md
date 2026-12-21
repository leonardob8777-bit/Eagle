# Hotd0g file access candidate

Eagle's isolated `EagleAdapters/Hotd0g/` transport derives the bookmark
serializer and FileProvider resolution approach from [hotd0g](https://github.com/lostfnm/hotd0g)
by Simon Münch (`lostfnm`), commit
`74196365492f8c1132587869b60984aa7f8ab978`.
The small application-identifier mismatch diagnostic was informed by
[Samae](https://github.com/Mikasa-san/Samae), commit
`307bdaa76f16b52242a090d7e27fd3100c21d3c0`; its file access code is
not included in this transport.

The upstream code is GPL-3.0-or-later. The complete GPL-3.0 text is included
as `LICENSE_hotd0g_GPL3.txt`. The Eagle adaptation selects a carrier explicitly,
restricts requests to existing Passcode and Wallet Card targets, bounds each
request, and does not log file paths, app identifiers or token material. It does
not import another app's tokens or grant kernel, RemoteCall, or SpringBoard
renderer access.

The selected carrier must be a LocalStorage FileProvider folder. The native
route uses upstream's LocalStorage `fid=<inode>` approach for Library. It first
tries `lstat` on the exact requested directory. When that fails, only the two
entry points `Library/Caches` and `Library/Passes/Cards` may run a bounded
`fsgetpath` search (at most 1.2 million inodes and 10 seconds). The search
compares only those exact paths, retains no other names, and retries a failed
search after 30 seconds. Successful inode hints last until the carrier changes;
the daemon's resolved URL must still equal the exact requested directory.
The transport does not grant the broad Library ancestor automatically. If the
inode or exact scope is unavailable, it fails closed. Whether the daemon
issues a usable scope depends on signing, iOS version and device. It is an
experimental candidate until physical Apply and Restore are verified. A failed
grant must not be counted as support.
