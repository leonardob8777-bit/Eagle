# Vendored dependencies

- `libgrabkernel2` is by
  [Alfie CG](https://github.com/alfiecg24) and vendored from
  [alfiecg24/libgrabkernel2](https://github.com/alfiecg24/libgrabkernel2) at
  commit `e015c73aee6c2d3f6b0aad3fa629fe4c0429b7a6` (MIT).
- `partial` is from [dhinakg/partial](https://github.com/dhinakg/partial),
  commit `31667c15c069333400432fb0e367ac4787ec5ce0` (MIT).

The source is compiled directly into Terminus. Local changes are limited to
bounded network waits, HTTP response validation, and include paths used by the
single Xcode target.
