# Island Gallery cache swap, 2026-12-14

The Island package preparer validated 17 staged frames, deleted the previous
cache directory, then moved the staging directory into place. An injected
`moveItem` failure reproduced an empty destination. The earlier bytes were
irretrievable through the Gallery cache path.

The preparer now parks the prior cache under a unique name in the same cache
directory. It restores that cache if publishing the staged frames or saving
the manifest fails. It discards the backup only after both steps succeed. If
restoration also fails, `CacheCommitError.recoveryFailed` identifies the
retained backup; it does not claim that Gallery recovered automatically.

Evidence:

- Red: `verify_eagle_island_package.py` failed in the injected staging move
  scenario with `A failed staging move must preserve the prior cache`.
- Green: 70 existing public/owned package scenarios and the added parking,
  staging, recovery and manifest failure scenarios passed on an iOS 26.5
  Simulator, using the production Swift package preparer and real temporary
  files. ZIP, hash, frame validation and cancellation scenarios still passed.
- `verify_eagle_island_catalog_loader.py`: 528 scenarios passed.
- `verify_eagle_island_action_flow.py`: 640 scenarios passed.
- `verify_island_apply_gate.py`: 40 concurrent attempts rejected.

The simulator test does not execute SpringBoard Apply or prove an iOS 26
device effect. A failed backup cleanup can leave a private cache backup, and
automatic recovery after a failed rollback is still separate work.
