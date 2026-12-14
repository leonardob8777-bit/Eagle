# Named memory entry lifetime

## Finding

`vmcreateshmemwithobj` creates a Mach named memory entry for every page mapped
into Eagle. The returned `vmshmem.port` has no readers in the repository, and
the port right was never released. Repeated decryption or RemoteCall activity
could accumulate send rights and retain VM object references until process
exit. An early rejection of a submap or kernel object also left its right open.

## Change

Release the named-entry send right after `mach_vm_map` establishes the local
mapping, including when mapping fails. Release it on the early entry rejection
and if `mach_make_memory_entry_64` fails after setting the port output. The
returned mapping and its lifetime remain caller-owned; the unused `port`
field stays null. No kernel object layout, offset or remote-write logic changes.

## Verification

`scripts/verify_vm_shmem_port_lifetime.py` compiles the actual helper with
AddressSanitizer and UndefinedBehaviorSanitizer and injects allocation, entry,
validation and mapping failures. It checks one port release on every path
where a port exists. A separate fixture uses the macOS Mach APIs to prove a
mapping remains readable and writable after its named-entry right and source
mapping are released. An unsigned Debug `iphoneos` arm64e build succeeded.
The host fixture does not prove the modified remote VM object path
on a physical iPhone; that remains a device test.

## Separate finding

`RemoteCall` caches page mappings. When that cache is full,
`get_shmemForPage:` drops a newly returned mapping without deallocating it.
The cache also has no teardown for accepted mappings. This worktree limits its
change to the named-entry port right; local mapping ownership needs a separate
review of `RemoteCall` destruction and quarantine semantics.
