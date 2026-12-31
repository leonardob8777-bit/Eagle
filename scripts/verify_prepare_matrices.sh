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
LARA_ROUTE_SOURCE="$PROJECT_ROOT/EagleSources/EagleAdapters/Access/EagleLaraKernelRoute.swift"
TERMINUS_PROFILE_SOURCE="$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleTerminusProfile.swift"
TERMINUS_ROUTE_SOURCE="$PROJECT_ROOT/EagleSources/EagleAdapters/Access/EagleTerminusKernelRoute.swift"
MATRIX_SOURCE="$PROJECT_ROOT/scripts/verify_prepare_support_matrix.swift"
LARA_ROUTING_SCRIPT="$PROJECT_ROOT/scripts/verify_lara_prepare_routing.py"
LARA_PROFILE_CACHE_STUB="$TEMP_DIR/LaraProfileCacheStub.swift"

# Host-only matrix: model an empty cache without linking the native profile API.
# Controlled positive/negative cache responses are covered by the Lara suite.
cat > "$LARA_PROFILE_CACHE_STUB" <<'SWIFT'
func lara_profile_supported(
    _ machine: UnsafePointer<CChar>, _ build: UnsafePointer<CChar>
) -> Bool { false }
SWIFT

compile_and_run() {
  local name="$1"
  shift
  local executable="$TEMP_DIR/$name"

  swiftc \
    -parse-as-library \
    -swift-version 5 \
    -default-isolation MainActor \
    -strict-concurrency=minimal \
    "$@" \
    "$SUPPORT_SOURCE" \
    "$ACCESS_ROUTE_SOURCE" \
    "$LEGACY_ADAPTER_SOURCE" \
    "$LARA_ROUTE_SOURCE" \
    "$TERMINUS_PROFILE_SOURCE" \
    "$TERMINUS_ROUTE_SOURCE" \
    "$LARA_PROFILE_CACHE_STUB" \
    "$MATRIX_SOURCE" \
    -o "$executable"
  "$executable"
}

echo "Verifying public Prepare support matrix..."
compile_and_run public

echo "Verifying laboratory Prepare support matrix..."
compile_and_run laboratory -D EAGLE_A18_PREPARE_LAB

echo "Verifying Lara routing with controlled host-only profile responses..."
python3 "$LARA_ROUTING_SCRIPT"

echo "Prepare support matrices passed."
