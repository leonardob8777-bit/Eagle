#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMP_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/eagle-terminus-profiles.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT

xcrun swiftc -swift-version 5 -parse-as-library \
  "$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleAccessRoute.swift" \
  "$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleTerminusProfile.swift" \
  "$PROJECT_ROOT/scripts/verify_terminus_profile_capabilities.swift" \
  -o "$TEMP_DIR/verify"
"$TEMP_DIR/verify"
