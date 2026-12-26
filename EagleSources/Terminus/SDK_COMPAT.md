# Terminus SDK compatibility note

This checkout is built with Xcode 26.6 and the iPhoneOS 26.5 SDK. The pinned
Terminus source expects the iOS 27 `HOST_VM_INFO64` reply to contain 104
32-bit words (`0x1a0` bytes), as enforced by its original static assertions
in `sources/krw/krw.m`. The local SDK instead declares 62 words (`0xf8`
bytes), so compiling Terminus unchanged fails at those assertions.

Eagle's `krw.m` adaptation replaces the SDK structure with an opaque
104-word buffer and uses that count for the existing `host_statistics64`
calls. The source never accesses named fields of the structure. When built
with an iOS 27 SDK, compile-time assertions also require its declared layout
to match the 104-word upstream expectation.

This change makes the source compile against the available SDK. It does not
prove that the runtime ABI, kernel read/write, initialization, cleanup, or
any Eagle feature works on a physical iOS 27 device. Those need validation
on each exact supported machine/build before enabling feature claims.
