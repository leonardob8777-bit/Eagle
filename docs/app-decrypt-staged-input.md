# App Decrypt staged input

App Decrypt copies an installed app bundle into Eagle's private work directory before changing any binary. The main executable is now passed to the native decrypt adapter using that copied path for both input and output, matching the existing framework route. The original installed bundle is only the source of the copy.

In `decrypt.m`, `decrypt_binary_pid` reads `binaryPath` into memory before parsing and calling `decrypt_to_output`. The latter uses the loaded bytes and process mapping, then writes `outputPath`; it does not reopen the original input path. The focused adapter fixture verifies the staged input/output pair, and the full iOS build must still be run after integration.

This route avoids a separate read of the installed bundle after copying it. It does not remove the native memory peak: the native function holds the loaded binary and another full decrypted buffer, and its fallback can allocate a process memory region if file reading fails. Device export, output contents, and memory behavior remain unverified.
