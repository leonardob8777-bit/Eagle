# DarkSword PosterBoard occupied destination guard

# Integration

The change reviewed in the DarkSword rollback laboratory was integrated as
`e1764384`. It makes
`PosterBoardWriter.install` reject an already present destination, including
a dangling symlink, using `lstat`. It never deletes an existing UUID merely
because its fingerprint matched. All current production callers choose a
fresh random UUID, so this removes a legacy replacement case without changing
the normal route. The write-only saved-UUID route cannot inspect its target
and remains unchanged.

`verify_posterboard_writer.py` proves an absent destination passes the guard
and existing directory/symlink entries remain. `verify_posterboard_safety.py`
compiles and exercises the writer's host import fixture, and checks critical
call order in current Eagle source without requiring a historical Lara commit.
The
`descriptorAlreadyExists` message now states that an occupied destination was
left unchanged in English, Spanish, Chinese, Russian and Vietnamese.

Neither host test proves a normal import on an iPhone. The guard alone cannot
prevent a concurrent replacement *after* `lstat`, and the batch rollback and
failed-import cleanup remain unsafe in production; they have only a host
quarantine candidate on branch
`experiment/eagle-ds-pb-owner-receipt-20261220` (`80d07708`). That host
laboratory carries a staged identity through pending/installed receipts and
tests crashes and substituted destinations. Production still passes URLs only
through batch rollback and user Restore; the real `.Trash` move, iOS sandbox
permissions and selective recovery need signed-device evidence before that
candidate can be integrated.
The diagnostic Restore method now reports only that its request returned
without error; it explicitly leaves exact UUID removal and visible effect
unverified. The generic before/after access checks do not read back the UUID
or prove which descriptor was removed. Gallery does not currently call that
method while experimental mutation is paused. The candidate also assumes
both source and private quarantine directories are owned by the current user,
which must be checked on device.
The collision refusal was integrated separately from quarantine. Its
user-facing error and ordinary import still need device regression testing
before release. A metadata-denied `lstat` now fails closed even if a subsequent
`.Trash` move might have worked; this case also needs a physical check.
