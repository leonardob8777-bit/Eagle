# Styles recovery: bounded descriptor read

`EagleStyleRecoveryFileReader.readDataIfPresent` used to inspect a record with
`FileManager.attributesOfItem` and then reopen its pathname through
`Data(contentsOf: .mappedIfSafe)`. A replacement between those steps could make
Undo read a different file. A FIFO or link at that point could also change the
read behavior. The old reader had no explicit file-size limit.

The reader now opens the immediate recovery directory with `O_NOFOLLOW`, opens
the record relative to that descriptor with `O_NOFOLLOW | O_NONBLOCK`, checks
regular-file type and observed identity/size, and reads the same descriptor.
The shared bounded-data helper maps the verified descriptor where possible to
keep the prior low resident-memory behavior; if mapping is unavailable, it
copies at most the stated limit. Both paths reject a record above 1 GiB before
mapping or allocating it. A rejected record remains on disk and causes a tagged
read error, so restore cannot silently select another source.

The 1 GiB limit leaves room for Eagle's existing 192 MiB wallpaper-rescue
payload, a 20 MiB Card image, and multiple Passcode variants (each read at no
more than 8 MiB). The Passcode cache scan has no global variant-count limit,
so a preexisting exceptional backup above 1 GiB will require recovery work
before Undo can read it. This change does not rewrite or delete such a backup.

Both Styles writers now reject raw image payload totals above the limit before
encoding, then check the exact encoded plist size before publishing. `begin`
requires an additional 1 MiB of space for component names and installed
PosterBoard paths that are added after the initial snapshot. Eagle accepts at
most 64 descriptors per Tendies install; the reserved space is intentionally
larger than the expected growth. A backup that cannot leave this margin stops
before any native style effect.

If a later commit write fails, Eagle keeps `PendingChange.plist` and
the previous `LastChange.plist` byte for byte and stops the remaining selected
components. This preserves evidence, but Pending alone is not a functional
Undo: it may lack the paths produced by the effect. If Pending has a different
transaction ID from LastChange, Undo and new style application refuse the
older record and direct the user to Guardian. Automatic cleanup checks that
Pending belongs to its own transaction before removing it. The explicit
Guardian discard action remains available. A matching transaction ID remains
valid if Pending removal failed after a successful commit. Old records with no
transaction ID cannot be matched reliably; while such a Pending exists, Undo,
new actions and automatic clearing stop until the user resolves it in Guardian.
`commit` also requires its own nonempty transaction ID to match Pending, or
LastChange when Pending is absent. A late commit from an older action cannot
replace the newer backup or remove its Pending.
Undo and automatic cleanup decode each recovery record once per check, including
large snapshots, before comparing transaction IDs.
A transient storage failure can still leave an applied effect requiring manual
recovery; the UI reports Undo unavailable rather than claiming a verified
restore.

Scratch fixtures cover valid binary and XML records, a 20 MiB Card payload,
legacy Lara-directory migration, a regular-file replacement, link and FIFO
replacements, an immediate parent-directory replacement, and a sparse file
one byte over the limit. They do not prove a physical-device restore or
protect against all possible in-place modifications or ancestor-directory
replacement races.

Writer fixtures compile the production Stores and reader with a reduced cap.
They verify that an oversized preflight does not publish a new Pending, a
post-begin oversized commit preserves both Pending and the older LastChange,
and transaction C cannot begin, commit, overwrite or automatically discard
transaction B. A late A commit after B finishes also leaves B's bytes intact,
raw and encoded OriginalPasscode excess preserve first originals, and a valid
smaller commit still produces Undo. Separate processes verify that transaction
A's LastChange is rejected while transaction B remains pending, and that a
same-transaction Pending is accepted. A separate legacy fixture verifies that
an unidentifiable Pending requires explicit Guardian cleanup.
