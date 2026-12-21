#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE_ROOT="$(mktemp -d /private/tmp/eagle-hotd0g-inode.XXXXXX)"
trap 'rm -rf "$FIXTURE_ROOT"' EXIT
xcrun --sdk macosx clang -fobjc-arc -fblocks -D EAGLE_HOTD0G_NATIVE_TEST \
  -framework Foundation \
  "$PROJECT_ROOT/EagleSources/EagleAdapters/Hotd0g/Hotd0gShim.m" \
  "$PROJECT_ROOT/scripts/verify_hotd0g_inode_scan.m" \
  -o "$FIXTURE_ROOT/verify_hotd0g_inode_scan"
"$FIXTURE_ROOT/verify_hotd0g_inode_scan"
