#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMP_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/eagle-terminus-journal.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT

xcrun swiftc -swift-version 5 -parse-as-library \
  "$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleAccessRoute.swift" \
  "$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleTerminusProfile.swift" \
  "$PROJECT_ROOT/EagleSources/EagleCore/Access/EagleTerminusAttemptJournal.swift" \
  "$PROJECT_ROOT/scripts/verify_terminus_attempt_journal.swift" \
  -o "$TEMP_DIR/verify"

ATTEMPT_ID="$("$TEMP_DIR/verify" begin "$TEMP_DIR/state")"
"$TEMP_DIR/verify" interrupted "$TEMP_DIR/state"
"$TEMP_DIR/verify" finish "$TEMP_DIR/state" "$ATTEMPT_ID"
"$TEMP_DIR/verify" next "$TEMP_DIR/state"
"$TEMP_DIR/verify" unprofiled "$TEMP_DIR/generic"
