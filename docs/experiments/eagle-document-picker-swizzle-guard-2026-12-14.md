# Document picker startup guard

`EagleApp.init` exchanges the document picker initializer with Eagle's
`asCopy` fix. The old code force-unwrapped both Objective-C method lookups,
which could terminate Eagle before its first screen if a system version no
longer exposes either selector. The exchange now runs only when both methods
exist; otherwise startup continues and records that the fix was unavailable.

The normal picker path is unchanged when both selectors exist. This source
guard and an unsigned build cannot prove that file import works on a new iOS
version; that still requires a device test.
