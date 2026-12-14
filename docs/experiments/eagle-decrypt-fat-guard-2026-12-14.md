# FAT Mach-O recursion guard

## Finding

`parse_macho` selects an ARM64 slice from a FAT binary and calls itself on that
slice. A crafted FAT header can point its slice at offset zero, causing the
parser to repeat the same call until the process exhausts its stack. A nested
FAT slice has the same unbounded recursion risk. This parser handles files
selected for the app decryption/export operation.

## Change

Require the selected slice to start with a thin Mach-O magic before entering
the existing parser again. The existing thin Mach-O handling and bounds checks
remain in place. This rejects self-references and nested FAT input without
changing valid thin or FAT ARM64 binaries.

## Verification

`scripts/verify_app_decrypt_fat_recursion.py` extracts the actual native parser,
compiles it with AddressSanitizer and UndefinedBehaviorSanitizer, and checks a
self-referential FAT, nested FAT, thin 64-bit Mach-O and valid FAT wrapper.
The new fixture passed, as did `verify_app_decrypt_access.py`,
`verify_app_decrypt_vm_fallback.py` and `verify_eagle_native_names.py`. An
unsigned Debug `iphoneos` arm64e build succeeded. No device decryption was
performed, so device runtime behavior remains unverified.
