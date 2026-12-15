# Styles descriptor reads: bounded file descriptors

`snapshotDescriptors` already checked `URLResourceValues.fileSize` before
`Data(contentsOf: .mappedIfSafe)`, then reopened the pathname. A replacement
after the metadata check could make that second read larger or redirect it.
Restore also verified each written file with a pathname read without an
independent size limit.

Both reads now traverse directory components with `openat` and `O_NOFOLLOW`,
observe the leaf with `fstatat(AT_SYMLINK_NOFOLLOW)`, and open it relative to
that same parent. The opened descriptor must match device, inode and size.
Snapshot maps at most 64 MiB per file and 192 MiB total using Eagle's existing
bounded reader. Restore readback uses a bounded copy whose maximum is the
expected written size. Format, paths and write/delete behavior are unchanged.

The scratch fixture executes the extracted production engine with a valid
20 MiB Snapshot/Restore, a sparse file one byte above 64 MiB, size changed
after metadata observation, and a test-only hook that replaces the leaf with
a same-size regular file or symlink between `fstatat` and `openat`. The latter
two are rejected without reading the replacement. Both descriptor fixtures
pass. The hook exists only in extracted test source, not production.

This does not guarantee that a file observed by `URLResourceValues` is still
the same inode when the descriptor walk starts. A same-size replacement
*before* `fstatat` can be read, though it remains bounded and is opened from
the checked directory path. An in-place truncation of a mapped file may still
fault while decoding its bytes. Concurrent replacement of a parent directory
and late Restore I/O failures also remain outside this change. These tests
do not prove behavior or visible restoration on an iPhone.
