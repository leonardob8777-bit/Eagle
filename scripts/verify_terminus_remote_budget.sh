#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-budget.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun clang -std=c11 -Wall -Wextra -Werror \
  -I "$project_root/EagleSources/TerminusRemote" \
  "$project_root/scripts/verify_terminus_remote_budget.c" \
  -o "$test_dir/verify-budget"
"$test_dir/verify-budget"

source_file="$project_root/EagleSources/TerminusRemote/EagleTerminusLegacyRemoteSession.m"
rg -q --fixed-strings 'clock_gettime(CLOCK_MONOTONIC' "$source_file"
rg -q --fixed-strings 'EagleTerminusLegacyCallTimeoutMillis(' "$source_file"
rg -q --fixed-strings 'EagleTerminusLegacyEndTimeoutMillis(' "$source_file"
zsh "$project_root/scripts/verify_terminus_remote_quarantine.sh"
