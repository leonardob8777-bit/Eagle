#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-atomic.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

source_dir="$project_root/EagleSources/TerminusRemote"
xcrun clang -std=c11 -O2 -Wall -Wextra -Werror \
  -I "$source_dir" \
  "$project_root/scripts/verify_terminus_atomic_read.c" \
  "$source_dir/EagleTerminusAtomicRead.c" \
  -o "$test_dir/verify-atomic-read"
"$test_dir/verify-atomic-read"

ios_sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
rg -q --fixed-strings '_OSAtomicAdd64' "$ios_sdk/usr/lib/libSystem.B.tbd"
xcrun --sdk iphoneos clang -std=c11 -O2 -Wall -Wextra -Werror \
  -target arm64e-apple-ios16.0 -isysroot "$ios_sdk" \
  -I "$source_dir" -c "$source_dir/EagleTerminusAtomicRead.c" \
  -o "$test_dir/atomic-read-arm64e.o"
echo 'PASS: iPhoneOS SDK exports OSAtomicAdd64; helper compiles arm64e'
