#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-remote-journal.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc -swift-version 5 -parse-as-library \
  "$project_root/EagleSources/EagleCore/Access/EagleAccessRoute.swift" \
  "$project_root/EagleSources/EagleCore/Access/EagleTerminusProfile.swift" \
  "$project_root/EagleSources/EagleCore/Access/EagleTerminusAttemptJournal.swift" \
  "$project_root/scripts/verify_terminus_remote_journal.swift" \
  -o "$test_dir/verify"
"$test_dir/verify" "$test_dir/state"
