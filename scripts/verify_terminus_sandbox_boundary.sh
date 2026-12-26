#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-sandbox.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc -swift-version 5 -parse-as-library \
  "$project_root/EagleSources/EagleCore/Access/EagleAccessRoute.swift" \
  "$project_root/EagleSources/EagleCore/Access/EagleTerminusProfile.swift" \
  "$project_root/EagleSources/EagleAdapters/Access/EagleTerminusSandboxBoundary.swift" \
  "$project_root/scripts/verify_terminus_sandbox_boundary.swift" \
  -o "$test_dir/verify"
"$test_dir/verify"
