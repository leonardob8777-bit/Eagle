# Atomic font and emoji cache publication, 2026-12-15

## Finding

The repository Store validated a downloaded font, then removed any existing
cache file before moving the new file into place. If that move failed, the
older cached font or emoji was already gone. The host fixture reproduced this
through the actual Store with an injected failing replacement: the prior
`font.ttf` could no longer be read.

## Change

The Store now copies each validated download into a unique hidden directory
beside its cache destination, validates the staged copy using the same
transport and remote URL, then atomically renames its regular, single-link
payload over the old cache entry. A failed copy, validation or rename keeps
the old entry. The stage is cleaned with `unlinkat` on its opened directory
and `rmdir`, without recursive deletion. Valid cache names and the font and
emoji download routes are unchanged.

Foundation decodes percent escapes in `URL.lastPathComponent`: a catalog URL
ending in `..%2F..%2Fsecret.ttf` previously produced `../../secret.ttf` and
could escape the repository cache directory. The shared font/emoji path
resolver now requires a single safe filename, rejects empty, `.` and `..`
repository names after sanitization, and checks standardized containment.
Malformed catalog entries are skipped before download or publication.

The cache root and repository directory must be real directories according to
`lstat`; the publisher rejects a directory or special file at the destination.
Renaming over a destination symlink replaces the link itself without writing
through it. A symlink supplied as the download source is rejected after copy
even when an injected validator accepts it.

## Verification and limits

`verify_font_cache_atomic_publish.py` runs both Store download routes using
scratch files. It checks failure preservation, successful update, temporary
and stage cleanup, directory and symlink handling, and failure before rename.
It also checks encoded traversal for font and emoji, invalid repository names,
a valid filename and a directory source rejected before copying.
The existing repository concurrency, transport, bounds, Store parity and
bundled catalog fixtures pass. No physical font apply or iOS 26 result is
claimed.

`lstat` is a preflight for cache directories, not a descriptor-pinned walk of
the whole path. An external process able to replace a directory between that
check and a later pathname operation could still redirect staging. Full
protection against such a concurrent path substitution would require an
`openat`/`renameat` workflow anchored to the app's cache directory. A process
crash can leave a hidden staging directory; it is ignored by cache lookups.
Cleanup after an adversarial source swap is best effort because a directory
copied into the stage will not be removed recursively. Copying and validating
up to 64 MiB again occurs synchronously on the Store's main actor; device UI
latency has not been measured.
