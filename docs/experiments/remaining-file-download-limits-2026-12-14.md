# Early limits for font and icon theme files

This isolated change builds on the bounded file transport in `94af3e47`. The
integration branch already limited JSON catalogs, previews and Island packages,
but the font binary and icon theme ZIP paths still waited for
`URLSession.download(from:)` to finish before checking their 64 MiB limits.

Both paths now use `EagleBoundedDownloadedData.fetchFile` with their existing
64 MiB constants. The transport cancels once the announced or received length
exceeds the caller's limit and returns an owned temporary file. The font path
still rejects local file URLs, handles saved fonts separately, requires HTTP
success, validates through CoreText and checks official catalog hashes. The
icon path still requires HTTP 200 and a regular, nonempty file, preserves the
remote extension for import and removes both its download and import copies.
The icon ZIP extractor's entry, expansion and PNG checks are unchanged.

The transport copies successful downloads through a 64 KiB buffer, adding up
to 64 MiB of temporary disk writes. A process crash during that copy can leave
one `eagle-download-<pid>-<uuid>` file until temporary storage is cleaned.
Normal errors and cancellation remove the copy. This change does not make icon
theme extraction cancellable after the download has completed.

Verification: `verify_font_repository_transport.py`,
`verify_font_catalog_bounded_network.py`, `verify_font_file_early_cap.py`,
`verify_icon_theme_import_limits.py`, and
`verify_icon_theme_directory_publisher.py` passed. The new HTTP fixture called
the live font transport and observed an advertised 65 MiB response cancelled
after 81,920 of 2,097,152 offered bytes, with no owned temporary file left.
It also checked 404 cleanup and file URL rejection. The icon gallery's real
remote endpoint was not contacted by these tests; its integration is covered
by source review and the Release build. Physical application and restoration
are separate, unverified gates.
