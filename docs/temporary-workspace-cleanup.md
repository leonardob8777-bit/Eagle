# Temporary workspace cleanup

App Decrypt writes unfinished work under `Documents/Decrypted/.tmp_<session UUID>-<attempt UUID>` and `.export_<session UUID>-<attempt UUID>.ipa`. Custom Media frames use `tmp/EagleCustomFrames-<session UUID>-<package UUID>`. The UUID before the final identifier is created once per Eagle process. A new export or frame render removes only matching names from earlier process sessions. This cannot remove an active attempt in the current process, including concurrent frame preparations.

Custom Media video imports use `tmp/EagleMedia-<session UUID>-<import UUID>.(mov|mp4|m4v)`. Before copying another picker video, the importer removes exact previous-session names and the former `EagleMedia-<UUID>.(mov|mp4|m4v)` names. It excludes the current PhotosPicker source by file identity even if that source lives in `tmp` and has an old-looking name. The live import lease still removes its own file on normal release.

Cleanup also recognizes the older exact names `.tmp_<UUID>`, `.export_<UUID>.ipa`, and `EagleCustomFrames-<UUID>`. It checks the expected file type with `lstat` before deletion. It never removes completed IPA files, symbolic links, malformed names, unrelated files, or the ambiguous former `.tmp_<bundle ID>` folders.

Cleanup is best effort and runs when the relevant workflow next starts. A crash can leave temporary data until that workflow is used again. The tests create prior-session, current-session, legacy, unrelated and symbolic-link entries and verify the precise removal set. No device export or system effect is inferred from these file tests.
