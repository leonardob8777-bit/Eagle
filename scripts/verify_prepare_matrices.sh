#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMP_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/eagle-matrix.XXXXXX")"

cleanup() {
  rm -rf "$TEMP_DIR"
}
trap cleanup EXIT

SUPPORT_SOURCE="$PROJECT_ROOT/EagleSources/funcs/isunsupported.swift"
ACCESS_ROUTE_SOURCE="$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleAccessRoute.swift"
LEGACY_ADAPTER_SOURCE="$PROJECT_ROOT/EagleSources/EagleAdapters/Access/EagleLegacyDarkSwordRoute.swift"
TERMINUS_PROFILE_SOURCE="$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleTerminusProfile.swift"
TERMINUS_ROUTE_SOURCE="$PROJECT_ROOT/EagleSources/EagleAdapters/Access/EagleTerminusKernelRoute.swift"
MATRIX_SOURCE="$PROJECT_ROOT/scripts/verify_prepare_support_matrix.swift"

compile_and_run() {
  local name="$1"
  shift
  local executable="$TEMP_DIR/$name"

  swiftc \
    -parse-as-library \
    "$@" \
    "$SUPPORT_SOURCE" \
    "$ACCESS_ROUTE_SOURCE" \
    "$LEGACY_ADAPTER_SOURCE" \
    "$TERMINUS_PROFILE_SOURCE" \
    "$TERMINUS_ROUTE_SOURCE" \
    "$MATRIX_SOURCE" \
    -o "$executable"
  "$executable"
}

echo "Verifying public Prepare support matrix..."
compile_and_run public

echo "Verifying laboratory Prepare support matrix..."
compile_and_run laboratory -D EAGLE_A18_PREPARE_LAB

echo "Prepare support matrices passed."
