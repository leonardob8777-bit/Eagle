# Dock Gallery cache-hit frame reads, 2026-12-15

The remote Dock package cache previously checked `frameNN.png` with
`Data(contentsOf: .mappedIfSafe)` on `MainActor`. This followed a frame symlink
and could map an unbounded file before image validation. The Apply path already
has a separate descriptor-based receipt and native read-time verification.

The production cache-hit overload now opens the cache directory once with
`O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK` and reads each of the 1 or 17 frames
through `openat` with `O_NOFOLLOW | O_NONBLOCK`. It accepts regular files with
one link, at most 16 MiB each and 64 MiB for the full set. It reads no more than
the `fstat` size, requires EOF, and checks final size, inode, device, link count,
mtime and ctime. A final directory open rejects a path replaced during image
validation. The caller's `EagleDockGalleryFrameImage` still checks the PNG IHDR
before `UIImage`; the isolated `Read` injection overload retains its historical
URL, `.mappedIfSafe`, callback order, early stop, and 1/17-frame behavior.

The new fixture first failed on the old source because a symlink frame reached
the validator. With this change, it accepts 1 and 17 regular frames, including
exactly 16 MiB per frame and 64 MiB total, and rejects
frame symlinks, FIFOs, directories, hardlinks, frames over 16 MiB, a 17-frame
set over 64 MiB, a directory symlink, and a directory replaced during
validation. The existing 21-case public callback parity fixture passes. The
UIKit adapter compiles with its IHDR-before-UIImage guard. The original Dock
receipt/native identity fixture passes. Core modules compile for iOS arm64 in
Debug and Release.

This is still synchronous work on `MainActor`: a valid 64 MiB set can take time
to read and decode, so UI responsiveness is not proven for the largest allowed
package. A cache hit does not verify the bytes against the publisher's original
ZIP hash; Apply still makes a fresh receipt for the bytes present at that time.
No physical device application or iOS 26 effect is established by these tests.
