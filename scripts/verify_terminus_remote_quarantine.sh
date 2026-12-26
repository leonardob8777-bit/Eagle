#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-quarantine.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

lease_dir="$project_root/EagleSources/kexploit/TaskRop"
xcrun clang -std=c11 -Wall -Wextra -Werror -pthread \
  -I "$lease_dir" \
  "$project_root/scripts/verify_terminus_remote_quarantine.c" \
  "$lease_dir/EagleNativeRemoteLease.c" \
  -o "$test_dir/verify-quarantine"
"$test_dir/verify-quarantine"

xcrun --sdk iphoneos clang -target arm64e-apple-ios16.0 -fobjc-arc -fblocks \
  -fsyntax-only -I "$project_root/EagleSources/Terminus/sources/krw" \
  -I "$project_root/EagleSources/TerminusRemote" \
  -I "$lease_dir" \
  "$project_root/EagleSources/TerminusRemote/EagleTerminusLegacyRCCompat.m" \
  "$project_root/EagleSources/TerminusRemote/EagleTerminusLegacyRemoteSession.m"
echo 'PASS: legacy session adapter typechecks for iOS arm64e'
