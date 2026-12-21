#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE_ROOT="$(mktemp -d /private/tmp/eagle-hotd0g-transport.XXXXXX)"
trap 'rm -rf "$FIXTURE_ROOT"' EXIT
export EAGLE_HOTD0G_TEST_ROOT="$FIXTURE_ROOT/Library"
xcrun swiftc -D EAGLE_HOTD0G_TEST \
  "$PROJECT_ROOT/EagleSources/EagleAdapters/Hotd0g/EagleHotd0gTransport.swift" \
  "$PROJECT_ROOT/scripts/verify_hotd0g_transport.swift" \
  -o "$FIXTURE_ROOT/verify_hotd0g_transport"
"$FIXTURE_ROOT/verify_hotd0g_transport"
