# Early limits for remote preview and Island package downloads

Branch: `experiment/eagle-remote-media-early-cap`, based on integration commit `45ef2a96`.

## Previous behavior

- `EagleRemoteMediaLoader` checked the 40 MiB limit after `URLSession.download(for:)` finished.
- Island's package worker checked `manifest.byteCount` after the package download finished. A supported manifest allows up to 34 MiB.
- Both consumers use a temporary file and map it for image or ZIP validation.

## Change

`EagleBoundedDownloadedData.fetchFile` reuses the existing task-specific download delegate. It cancels when announced or received bytes exceed the caller's limit. Its delegate opens the URLSession temporary file while the callback still owns it. The caller then copies from that descriptor into an owned temporary file using a 64 KiB buffer. This preserves the callers' `(URL, URLResponse)` contract, mapped reads, validation, retries, cancellation and deferred file removal.

The preview caller uses 40 MiB. Island uses the exact `manifest.byteCount`, so a response larger than its declared package can be cut before reaching the broader 34 MiB manifest maximum. The existing final size, HTTP status, hash, ZIP and frame checks remain in place.

The copy adds up to 40 MiB of temporary disk writes per successful preview, or 34 MiB per Island package. It does not allocate the whole file in RAM. A process crash during the copy may leave an `eagle-download-<pid>-<uuid>` file until the OS cleans temporary storage; normal errors and cancellation remove it. If this extra disk work is unacceptable in physical testing, retain this work in the isolated branch and consider a safe same-volume move or descriptor-backed mapping after separate validation.

## Verification

- `verify_bounded_download_lifecycle.py`: local HTTP GET/POST, announced and chunked oversize, active and immediate cancellation, file contents and cleanup.
- `verify_eagle_remote_media_early_cap.py`: production loader rejected an announced 41 MiB image; each retry received 81,920 of 2,097,152 offered bytes before cancellation.
- `verify_eagle_remote_media_gate.py`, `verify_eagle_remote_media_cache_mime.py`, `verify_eagle_remote_media_loader.py`: local validation, extensionless GIF MIME cache and preserved loader behavior.
- `verify_eagle_island_package.py`: 72 package scenarios on iOS 26.5 Simulator with real ZIP and image validation, temporary cleanup and cancellation. The package transport was injected; this does not verify real network delivery of a full Island theme.
- Unsigned `Eagle` Release build for generic iOS with `ARCHS=arm64e` passed after the final file-close check. No IPA was produced.

These checks do not verify visual playback, native theme application or restore on a physical device.
