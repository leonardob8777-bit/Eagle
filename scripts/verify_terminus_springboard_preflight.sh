#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-sb.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

sdk="$(xcrun --sdk macosx --show-sdk-path)"
clang -fobjc-arc -fblocks -isysroot "$sdk" \
  -I "$project_root/EagleSources/TerminusRemote" \
  -I "$project_root/EagleSources/Terminus/sources/krw" \
  -I "$project_root/EagleSources/kexploit/TaskRop" \
  "$project_root/scripts/verify_terminus_springboard_preflight.m" \
  "$project_root/EagleSources/TerminusRemote/EagleTerminusSpringBoardPreflight.m" \
  "$project_root/EagleSources/kexploit/TaskRop/EagleNativeRemoteLease.c" \
  -framework Foundation -o "$test_dir/et-sb-check"

"$test_dir/et-sb-check"
