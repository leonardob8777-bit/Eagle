# Theme ZIP extraction: independent safety gate

The verifier started on `experiment/eagle-theme-archive-oracle-20261220` and
the parent-link case was added on
`experiment/eagle-theme-parent-symlink-gate-20261220` from integration
`607fb7e4`. These branches change only the theme archive verifier and this
note; they do not change the extractor or an app binary.

The old verifier reconstructed an icon extractor from historical Lara Git
sources and compared it with current Eagle behavior. The new fixture compiles
the current EagleZIPArchive and EagleThemeArchiveExtractor directly. It checks
stored and deflated entries, Windows separators, metadata and traversal
skips, last-write-wins for duplicate ZIP filenames, CRC failure,
file/directory collision, malformed ZIP, and three
deliberate regressions. It also checks that Icon and Passcode callers copy
archives into freshly named temporary directories before extraction. It needs
no Git history.

## Reproduced destination escape

The strict cases create disposable directories:

    work/parent-nominal/link -> work/parent-outside
    destination: work/parent-nominal/link/output
    work/root-destination -> work/root-outside
    work/nested-destination/digits -> work/nested-outside
    work/leaf-destination/0.png -> work/leaf-outside/0.png
    ZIP entries: 0.png and digits/0.png

On the original source at d216aea0, all three extractions return without
error and write outside the root; the leaf case changes outside/0.png from
"original" to "new". The extractor checks double dots in the ZIP path but
does not reject a preexisting symlink in a destination component. The ordinary product callers
create random temporary directories, so a ZIP entry alone does not create
this symlink; the direct extractor API and a preexisting/racing destination
still expose the issue. The test requires root and nested links to reject
extraction without changing outside bytes. For a leaf link it accepts
replacing the link atomically with a regular file inside the extraction
root, as long as the outside target remains unchanged.

    GIT_DIR=/dev/null python3 scripts/verify_theme_archive_extractor.py
    PASS: stored/deflated entries, last duplicate wins, metadata/traversal skips, CRC/write stop and malformed ZIP
    PASS: three extractor regressions rejected without historical Lara source
    FAIL: preexisting destination symlink escape: root, nested, leaf

This is the RED baseline at d216aea0, not the current integration result.
Integration commit 1451c78e opens the extraction root and each child
directory without following links, then publishes a leaf file through its
opened parent directory. It closes the root, nested, and leaf cases. A second
review reproduced a remaining escape in that intermediate source: a symlink
in the **parent of the destination** is followed by the path-based
`createDirectory` before the root descriptor is opened. Extraction returns
without error and writes `work/parent-outside/output/0.png`.

The expanded gate is RED only for that parent case on 1451c78e:

    GIT_DIR=/dev/null python3 scripts/verify_theme_archive_extractor.py
    PASS: stored/deflated entries, last duplicate wins, metadata/traversal skips, CRC/write stop and malformed ZIP
    PASS: three extractor regressions rejected without historical Lara source
    FAIL: preexisting destination symlink escape: parent

The candidate under integration review anchors creation and traversal at a
trusted app temporary-directory descriptor. Its relative components use
`openat` with `O_NOFOLLOW` and `mkdirat`. The updated verifier was run against
that candidate via `--extractor-source`; ordinary import, duplicate entries
and all four link positions passed:

    GIT_DIR=/dev/null python3 scripts/verify_theme_archive_extractor.py \
      --extractor-source /Users/leonardobaptiste/.codex/worktrees/eagle-stability-integration/Eagle/EagleSources/EagleCore/Archives/EagleThemeArchiveExtractor.swift
    PASS: stored/deflated entries, last duplicate wins, metadata/traversal skips, CRC/write stop and malformed ZIP
    PASS: three extractor regressions rejected without historical Lara source
    PASS: parent symlink did not redirect extraction
    PASS: root symlink did not redirect extraction
    PASS: nested symlink did not redirect extraction
    PASS: leaf symlink did not redirect extraction

To run the other contracts against an old source while characterizing a fix:

    GIT_DIR=/dev/null python3 scripts/verify_theme_archive_extractor.py --skip-symlink-contract

This skip option is only a characterization mode; it does not make the strict
gate green on old source. The runner uses temporary files, never the device theme library
or system files. Its CRC/write cases assert that extraction stops before the
following entry. Caller cleanup and a physical import/Restore remain separate.
The optional `--extractor-source` path lets this branch test a candidate fix
in another worktree without editing its production source. The gate also
checks that a rejected parent link creates **no directory** through it.

## Compatibility review after containment

A separate comparison found that the first descriptor-walk implementation
skipped harmless ZIP names such as `digits//3.png` and `digits/./4.png`, which
the previous extractor accepted. The current walk collapses empty and `.`
components while still rejecting absolute paths, `..`, control characters
and symlink redirection. The stored and deflated fixtures now require both
names to appear at their normalized destinations. The temporary file's close
result is also checked before `renameat` publishes it. These host checks do
not replace physical Icon/Passcode import testing.
