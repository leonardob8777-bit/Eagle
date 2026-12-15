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
more than 8 MiB). The number of Passcode variants has no global writer limit,
so a preexisting exceptional backup above 1 GiB will require recovery work
before Undo can read it. This change does not rewrite or delete such a backup.

Scratch fixtures cover valid binary and XML records, a 20 MiB Card payload,
legacy Lara-directory migration, a regular-file replacement, link and FIFO
replacements, an immediate parent-directory replacement, and a sparse file
one byte over the limit. They do not prove a physical-device restore or
protect against all possible in-place modifications or ancestor-directory
replacement races.
