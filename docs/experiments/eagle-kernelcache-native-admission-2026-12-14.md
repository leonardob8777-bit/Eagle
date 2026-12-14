# Kernelcache and native stage admission — 2026-12-14

`EagleKernelCacheOperation` now owns one process-wide reservation for access
to the app kernelcache, XPF, and the shared native offset table. Fetch, import,
clear, cached startup resolution, Prepare, VFS initialization, and sandbox
opening use this reservation. A conflicting request fails without entering its
native stage. The reservation is a UUID protected by a short `NSLock` section;
the lock itself is never held across a worker or callback.

Normal Prepare initializes offsets only after the coordinator selects a
supported route and reserves the native RemoteCall lease. Rejected routes,
active workers, and denied leases therefore do not rewrite global offsets.
The private A18 one-shot lab reserves the cache first. For a new kernel stage,
it creates its durable journal and initializes offsets only after route and
native lease admission, before session teardown or kernel entry. A denied
route or lease leaves the one-shot record unused. If the journal cannot be
created, Eagle aborts the unused native lease without poisoning it.

Fetch and import keep ownership until their result is published on the main
queue. This prevents an older completion from setting `hasOffsets = true`
after Clear has run. The main Prepare view hands its verified fetch reservation
directly to sandbox opening, without an unlock between those stages. VFS and
sandbox retain ownership until their completion;
if the host disappears, they report failure and release ownership. The
existing sandbox coordinator still verifies the native result before setting
readiness.

Focused checks: `verify_kernelcache_operation_gate.py`,
`verify_prepare_view_busy_gate.py`, `verify_prepare_cleanup.py` (including
cache contention, pending Prepare/VFS/sandbox, and disappeared hosts), and
`verify_prepare_engine_components.py`, and
`verify_a18_lab_admission_order.py` (real private view method with denied,
unavailable, and admitted paths). Build and full-suite status are
recorded with the integration result, not inferred from these checks.

This reservation is in-process. It does not prove kernelcache board/build
identity, protect against a second process changing a shared Documents path,
or prove device-side effects on any iOS release. The A18 lab branch that
reuses an already verified primitive still records that reuse without seeking
a new native lease or entering the kernel. No physical A18 lab run was made
in this review.
