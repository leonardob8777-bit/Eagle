# Screen Time preferences backup and restore

The previous `screentime_disable` ignored a failed preference backup and removed the original file anyway. `screentime_enable` removed the current file before copying the backup, ignored copy and APFS owner/mode failures, and could report success when preferences were missing or wrong.

Disable now requires a regular, parseable plist backup before removing preferences. If creating the backup fails, the original remains and launchd is not patched. Preference removal uses `lstat` plus `unlink`, so a directory or symlink is rejected and a substituted directory cannot be removed recursively. A failed removal returns failure.

Enable copies a validated backup to a unique sibling file, validates that copy, applies owner and mode to the staged file when DarkSword is ready, and then uses `rename` to replace an existing regular preferences file. A failed copy or metadata step leaves the original preferences file in place. A nonregular destination is rejected. Enable still attempts to reactivate the launchd entries even if preference restoration fails, returning failure if either step fails; the existing screen reports possible partial effects and refreshes the configuration.

`scripts/verify_screentime_prefs_restore.py` extracts the production functions and uses temporary files. Its baseline fails because a backup-copy error removes the original and returns success. The corrected version covers successful backup/restore, absent backup, malformed/directory backup, partial backup and staging copies, APFS owner/mode errors, and symlink/directory destination protection. `verify_auxiliary_native_lease.py` continues to verify that the native lease is balanced.

## Limits

- A preference plist over 32 MiB is rejected before parsing to bound memory use. The original is preserved on this failure.
- Disable removes preferences before changing launchd. If the later remote patch fails, preferences may remain absent and launchd may be partially changed; the validated backup is kept for a subsequent enable. Automatic rollback was avoided because an older existing backup may not match the current preferences.
- An existing valid `.bak` is kept rather than overwritten, preserving the established restore point. If preferences have changed since that backup, a later disable does not create a new snapshot of those changes. A versioned backup policy needs a separate design.
- The staged restore is atomic at `rename`, but path replacement between validation and rename remains possible. A crash can leave a uniquely named staging file; normal error paths remove it best effort.
- If DarkSword is unavailable, the existing restore path still skips APFS metadata correction. Host fixtures do not prove device effects or iOS version compatibility.
