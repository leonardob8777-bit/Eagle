# Three App Bypass verified result, 2026-12-15

`AppsView.sbx3apbypass()` counted an app as processed when `removexattr`
returned success or `ENOATTR`, before its later `getxattr` readback. The
readback could still find the validation xattr. The screen is reachable from
Tweaks and already defines the bypass state by xattr absence.

The loop now increments the processed count only after `getxattr` confirms
`ENOATTR`. An ownership failure remains a logged warning and does not skip
the xattr attempt: that path may still succeed on some devices. App discovery,
sandbox readiness, ownership parameters, xattr removal, and the visible
navigation route remain unchanged. If no app reaches the verified state, the
diagnostic now says no app was processed.

`verify_three_app_result_gate.py` compiles the production handler against
temporary app bundles and simulated ownership/xattrs. It covers ownership
failure followed by successful xattr removal, successful ownership followed
by an xattr that remains, an already missing xattr, and an unready sandbox.
`verify_three_app_access.py` verifies the adapter and pins the narrow view
edit. These host checks do not prove physical iPhone behavior, metadata
persistence or compatibility on a specific iOS release. If xattr state changes
after readback, this handler has no transaction or rollback mechanism.
