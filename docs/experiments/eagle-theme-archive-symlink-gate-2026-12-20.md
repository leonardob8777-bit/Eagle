# Theme ZIP extraction: independent safety gate

Branch: experiment/eagle-theme-archive-oracle-20261220, based on integration
commit d216aea0. This branch changes only the theme archive verifier; it does
not change the extractor or an app binary.

The old verifier reconstructed an icon extractor from historical Lara Git
sources and compared it with current Eagle behavior. The new fixture compiles
the current EagleZIPArchive and EagleThemeArchiveExtractor directly. It checks
stored and deflated entries, Windows separators, metadata and traversal
skips, CRC failure, file/directory collision, malformed ZIP, and three
deliberate regressions. It also checks that Icon and Passcode callers copy
archives into freshly named temporary directories before extraction. It needs
no Git history.

## Reproduced destination escape

The strict case creates disposable directories:

    work/link-destination/digits -> work/outside
    work/symlink.passthm: ZIP entry digits/0.png = "outside"

On the current source, extraction returns without error and writes
work/outside/0.png. It checks double dots in the ZIP path but does not reject
a preexisting symlink in a destination component. The ordinary product callers
create random temporary directories, so a ZIP entry alone does not create
this symlink; the direct extractor API and a preexisting/racing destination
still expose the issue. The test requires the extraction attempt to fail,
the outside file to remain absent, and the symlink to remain unchanged.

    GIT_DIR=/dev/null python3 scripts/verify_theme_archive_extractor.py
    PASS: stored/deflated entries, metadata/traversal skips, CRC/write stop and malformed ZIP
    PASS: three extractor regressions rejected without historical Lara source
    FAIL: preexisting destination symlink allowed a ZIP write outside extraction

Exit code is 1 until a production fix closes the symlink path. To run the
other contracts while that fix is prepared:

    GIT_DIR=/dev/null python3 scripts/verify_theme_archive_extractor.py --skip-symlink-contract

This skip option is only a characterization mode; it does not make the strict
gate green. The runner uses temporary files, never the device theme library
or system files. Its CRC/write cases assert that extraction stops before the
following entry. Caller cleanup and a physical import/Restore remain separate.
