# Fail closed before changing launchd disabled.plist

OTA and Screen Time both read launchd's shared `disabled.plist`, edit only their labels, then write the whole dictionary. Previously, a missing scratch address, failed path copy/open/read, failed remote buffer copy, or invalid plist became an empty dictionary. A later write could then erase unrelated launchd keys. A remote `mmap` result of `MAP_FAILED` was also accepted because callers checked only zero.

The readers now return `nil` on any uncertain read. Callers unmap the buffer, finish or quarantine RemoteCall through their existing cleanup helper, and return failure before editing labels or opening the plist for write. The read opens with `O_NONBLOCK | O_CLOEXEC`, loops to EOF with a maximum of 128 remote calls, and rejects an empty or buffer-filling result. A short read, FIFO, or possible truncation cannot be parsed as a complete configuration. A remote `MAP_FAILED` result is rejected before reading. Both readers and writers check `RemoteCall.isHealthy`, since its transport can return zero after becoming unhealthy. Both writers also check that the remote path copy succeeded before `open(O_TRUNC)`. The existing UI reports failure and refreshes the saved launchd configuration.

The new host fixture `scripts/verify_launchd_plist_read_failclosed.py` extracts the actual reader and caller bodies. It reproduces baseline success on `MAP_FAILED` and verifies no write on failures of mapping, scratch address, path copy, open, read, close, local allocation, remote buffer copy, and parsing. It also checks transport health after zero-valued remote results, the nonblocking open flags, the bounded read loop, FD closure, and rejection of 65536-byte and 65537-byte inputs. A valid plist must retain an unrelated label when the writer is reached. The writer fixture also reproduces baseline path-copy failure proceeding to `open(O_TRUNC)` and verifies the new early return.

## Limits

- An unreadable or absent `disabled.plist` now blocks OTA and Screen Time changes. The previous fresh-file fallback could not distinguish a genuinely absent file from transport failure, so retaining it risked erasing system configuration. A safe first-create flow would need a separate atomic design.
- A file of exactly 65536 bytes is rejected even if it could be valid; accepting a full buffer would make a larger file indistinguishable without a further read.
- The later writer still opens the pathname again. The current patch does not make the read and write one atomic transaction and cannot rule out concurrent changes between them.
- The host fixture checks control flow and data preservation with a fake RemoteCall. It does not prove launchd behavior or iOS version compatibility on a physical device.
