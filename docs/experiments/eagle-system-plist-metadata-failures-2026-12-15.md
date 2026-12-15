# OTA and Screen Time plist metadata failure handling

Both launchd writers update `/private/var/db/com.apple.xpc.launchd/disabled.plist` before correcting its owner and mode through APFS. Previously, an APFS failure was ignored and the native operation returned success. `OTAView` and `ScreenTimeView` then displayed a completed request even when ownership or permissions were unverified.

The writers now stop and return failure when `apfs_own` or `apfs_mod` fails. A failed owner check also skips `apfs_mod`, because a path substitution detected by `apfs_own` must not lead to a second mutation of the replacement object. The existing screens already describe a failed request as possibly partially changed and refresh their launchd configuration readback.

`scripts/verify_system_plist_metadata_failures.py` extracts the production writer bodies and runs them with fault-injected APFS and RemoteCall stubs. Baseline returned success when owner or mode failed; the corrected writers report failure. The fixture also covers complete writes, incomplete writes, buffer-copy failure, and the existing path where DarkSword is unavailable.

## Limits

- The plist write occurs before metadata correction. Failure may leave a changed plist, UID, or mode; this patch reports that uncertainty rather than claiming rollback.
- If DarkSword is unavailable, the existing launchd write path still skips APFS correction. The caller's configuration readback checks labels, not file metadata.
- A path replacement between the remote write and later APFS operations remains possible. APFS pins identity within each metadata operation, not across the entire remote transaction.
- `screentime_enable` also ignores preference-backup copy and APFS metadata failures; that restoration flow needs its own bounded correction and test.
- The host fixture and unsigned arm64e build do not prove the effect on a physical iPhone or any iOS version.
