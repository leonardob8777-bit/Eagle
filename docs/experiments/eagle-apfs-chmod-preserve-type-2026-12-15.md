# APFS Chmod preserves vnode type, 2026-12-15

The File Manager Chmod sheet parses input such as `755` as an octal `UInt16`
and forwards only permission bits. Native `apfs_mod` wrote that value into the
full 16-bit APFS mode field, which also contains the file type, then compared
the full `stat.st_mode` against `0755`. This could report failure after a
write missing the type bits. OTA and Screen Time already pass an explicit
`S_IFREG | 0644` mode; those callers need their current form preserved.

After opening and identifying the target descriptor, `apfs_mod` now adds the
opened object's type only when the request contains no type bits. An explicit
type must match that object; an unrepresentable mode fails before the kernel
write. The requested full mode is used for the existing APFS write and the
descriptor-pinned readback. No caller signature, compatibility route, offset
or kernel write primitive changed.

The host fixture compiles production `apfs.m` with a simulated kernel write
and scratch files. On the old source, permission-only Chmod for a regular file
and directory each wrote `0755` and then returned failure. On the new source,
the writer receives `S_IFREG | 0755` or `S_IFDIR | 0755`, and both readbacks
pass. An explicit mismatched type is rejected without a write; full-mode
regular-file calls continue to pass. These tests do not prove that a physical
iPhone persists APFS metadata changes. The descriptor identity and FIFO
protections are documented in the preceding APFS target-identity cut.
