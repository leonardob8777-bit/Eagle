# Live file-content VFS callbacks, 2026-12-15

## Finding

`EagleFileContentServices.live` still supplied `vfs_filesize` and `vfs_read`
closures directly. They used only the VFS operation lock, bypassing the
selected `EaglePrepareEngine`, its readiness check and the DarkSword adapter's
native Prepare lease. In current production sources `FileView` uses this
service only for synchronous Save; its load/export route uses the separate
generation-bound browser snapshot. Thus the two raw callbacks were dormant,
but could become unsafe if reused for a live file-content read later.

## Change

The size callback now calls `EagleAccessManager.vfssize`, which already checks
readiness and selects the active engine. The chunk callback calls a new
`EagleAccessManager.vfsreadChunk`. It rejects zero, negative, over 1 MiB and
overflowing offsets before dispatch, rejects empty or oversized results, and
uses `prepareEngine.readFileChunk`. The current DarkSword adapter takes its
native lease before entering VFS and releases it after the call. No engine
selection, OS admission or native algorithm changed.

These are live callbacks, not a replacement for the browser's captured
generation. Future asynchronous UI must keep using the snapshot route so an
old view cannot read or write into a newly prepared session.

## Verification and limits

The new fixture failed on the previous direct callback and then passed with
the selected engine. It exercises not-ready, valid, invalid-size, overflow and
engine-replacement cases using the production service and manager methods.
Existing file-content bindings, preview, Prepare cleanup and VFS native lease
fixtures pass. The unsigned iOS Release build exited with code 0 and produced
an `arm64e` executable with `libxpf.dylib` in the app. Device validation is a
separate gate; no physical read, Save or Restore is claimed by these fixtures.
