#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
DERIVED_DATA="$BUILD_DIR/DerivedData"
PRODUCT_NAME="Eagle"
EXPECTED_BUNDLE_ID="app.eagle.personalization"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/eagle-ipa.XXXXXX")"
VERIFY_MATRIX_SCRIPT="$PROJECT_ROOT/scripts/verify_prepare_matrices.sh"
VERIFY_TERMINUS_PROFILES_SCRIPT="$PROJECT_ROOT/scripts/verify_terminus_profile_capabilities.sh"
VERIFY_TERMINUS_JOURNAL_SCRIPT="$PROJECT_ROOT/scripts/verify_terminus_attempt_journal.sh"
VERIFY_POINTER_GUARDS_SCRIPT="$PROJECT_ROOT/scripts/verify_kernel_pointer_guards.sh"
FINAL_TEMP_IPA=""

cleanup() {
  rm -rf "$STAGING_DIR"
  if [ -n "$FINAL_TEMP_IPA" ]; then
    rm -f "$FINAL_TEMP_IPA"
  fi
}
trap cleanup EXIT

require_arm64e_slice() {
  local binary="$1"
  local arches
  if ! arches=$(xcrun lipo -archs "$binary"); then
    echo "ERROR: could not inspect Mach-O architectures: $binary" >&2
    exit 1
  fi
  case " $arches " in
    *" arm64e "*) ;;
    *)
      echo "ERROR: missing arm64e slice in $binary (found: $arches)" >&2
      exit 1
      ;;
  esac
}

mkdir -p "$BUILD_DIR"
if [ "${EAGLE_REUSE_DERIVED_DATA:-0}" != "1" ]; then
  rm -rf "$DERIVED_DATA"
fi
rm -f "$BUILD_DIR/xcodebuild.log"

if [ ! -x "$VERIFY_MATRIX_SCRIPT" ]; then
  echo "ERROR: compatibility verifier is missing or not executable: $VERIFY_MATRIX_SCRIPT" >&2
  exit 1
fi

"$VERIFY_MATRIX_SCRIPT"

if [ ! -x "$VERIFY_TERMINUS_PROFILES_SCRIPT" ]; then
  echo "ERROR: Terminus profile verifier is missing or not executable: $VERIFY_TERMINUS_PROFILES_SCRIPT" >&2
  exit 1
fi

"$VERIFY_TERMINUS_PROFILES_SCRIPT"

if [ ! -x "$VERIFY_TERMINUS_JOURNAL_SCRIPT" ]; then
  echo "ERROR: Terminus journal verifier is missing or not executable: $VERIFY_TERMINUS_JOURNAL_SCRIPT" >&2
  exit 1
fi

"$VERIFY_TERMINUS_JOURNAL_SCRIPT"

python3 "$PROJECT_ROOT/scripts/verify_prepare_native_lease_handoff.py"
python3 "$PROJECT_ROOT/scripts/verify_terminus_kernel_session_lease.py"
python3 "$PROJECT_ROOT/scripts/verify_terminus_feature_admission.py"
python3 "$PROJECT_ROOT/scripts/verify_terminus_pr15_readiness.py"
python3 "$PROJECT_ROOT/scripts/verify_terminus_unprofiled_gate.py"
python3 "$PROJECT_ROOT/scripts/verify_terminus_vfs_boundary.py"
zsh "$PROJECT_ROOT/scripts/verify_terminus_sandbox_boundary.sh"
python3 "$PROJECT_ROOT/scripts/verify_terminus_kernelcache_export.py"
zsh "$PROJECT_ROOT/scripts/verify_terminus_springboard_preflight.sh"
zsh "$PROJECT_ROOT/scripts/verify_terminus_atomic_read.sh"
zsh "$PROJECT_ROOT/scripts/verify_terminus_self_identity.sh"
zsh "$PROJECT_ROOT/scripts/verify_terminus_remote_quarantine.sh"
zsh "$PROJECT_ROOT/scripts/verify_terminus_remote_budget.sh"
zsh "$PROJECT_ROOT/scripts/verify_terminus_remote_journal.sh"
zsh "$PROJECT_ROOT/scripts/verify_terminus_duo_transfer.sh"

if [ ! -x "$VERIFY_POINTER_GUARDS_SCRIPT" ]; then
  echo "ERROR: kernel pointer verifier is missing or not executable: $VERIFY_POINTER_GUARDS_SCRIPT" >&2
  exit 1
fi

"$VERIFY_POINTER_GUARDS_SCRIPT"

# Optional test-IPA mode: EAGLE_TEST_IPA=1 injects the EAGLE_TEST_IPA Swift
# compilation condition (skips the first-run welcome, to save tester time).
# Left unset, the production build is byte-for-byte unchanged. This does NOT
# skip any verifier — the full gate above always runs.
EAGLE_CC_SETTING=""
if [ "${EAGLE_TEST_IPA:-0}" = "1" ]; then
  EAGLE_CC_SETTING='SWIFT_ACTIVE_COMPILATION_CONDITIONS=EAGLE_TEST_IPA $(inherited)'
  echo "Test-IPA mode: first-run welcome skipped (EAGLE_TEST_IPA)."
fi

echo "Building Eagle release..."
xcodebuild \
  -project "$PROJECT_ROOT/Eagle.xcodeproj" \
  -scheme Eagle \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  ${EAGLE_CC_SETTING:+"$EAGLE_CC_SETTING"} \
  build 2>&1 | tee "$BUILD_DIR/xcodebuild.log"

BUILT_APP="$DERIVED_DATA/Build/Products/Release-iphoneos/$PRODUCT_NAME.app"
if [ ! -d "$BUILT_APP" ]; then
  echo "ERROR: expected app was not produced at $BUILT_APP" >&2
  exit 1
fi
require_arm64e_slice "$BUILT_APP/$PRODUCT_NAME"

BUILT_INFO="$BUILT_APP/Info.plist"
APP_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$BUILT_INFO")
APP_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$BUILT_INFO")
APP_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUILT_INFO")
APP_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$BUILT_INFO")
if [ "$APP_BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" ] || [ "$APP_EXECUTABLE" != "$PRODUCT_NAME" ] ||
   [ -z "$APP_VERSION" ] || [ -z "$APP_BUILD" ]; then
  echo "ERROR: unexpected Eagle identity or empty version in built Info.plist" >&2
  exit 1
fi

# An incremental build may retain an old Frameworks copy after the project
# stops embedding it. Never publish a bundle that still carries or loads it.
if [ -e "$BUILT_APP/Frameworks/libgrabkernel2.dylib" ] || [ -L "$BUILT_APP/Frameworks/libgrabkernel2.dylib" ]; then
  echo "ERROR: stale libgrabkernel2.dylib remains in the built app; rebuild with fresh DerivedData" >&2
  exit 1
fi
LOAD_COMMANDS="$STAGING_DIR/eagle-load-commands.txt"
/usr/bin/otool -L "$BUILT_APP/$PRODUCT_NAME" > "$LOAD_COMMANDS"
if /usr/bin/grep -Fq 'libgrabkernel2.dylib' "$LOAD_COMMANDS"; then
  echo "ERROR: Eagle still links libgrabkernel2.dylib; remove that dependency before packaging" >&2
  exit 1
fi

# Check the product that will be copied into the IPA. Historical preference
# keys and the bundle identifier stay for existing users, but no Lara binary
# or manager may become an executable dependency again.
python3 "$PROJECT_ROOT/scripts/verify_no_lara_runtime_dependency.py" --app "$BUILT_APP"
python3 "$PROJECT_ROOT/scripts/verify_eagle_license_bundle.py" --app "$BUILT_APP"

# An incremental Release build can extract the current intents while skipping
# their SSU training phase. Generate from this build's metadata, never from an
# older IPA, so Scenes/Moments retain their English and Spanish shortcuts.
if [ -f "$BUILT_APP/Metadata.appintents/extract.actionsdata" ]; then
  INTENTS_TEMP="$STAGING_DIR/app-intents"
  mkdir -p "$INTENTS_TEMP"
  xcrun appintentsnltrainingprocessor \
    --extracted-metadata-path "$BUILT_APP/Metadata.appintents" \
    --infoplist-path "$BUILT_APP/Info.plist" \
    --bundle-id "$APP_BUNDLE_ID" \
    --product-path "$BUILT_APP" \
    --temp-dir-path "$INTENTS_TEMP" \
    --archive-ssu-assets
fi

PAYLOAD_DIR="$STAGING_DIR/Payload"
PACKAGED_APP="$PAYLOAD_DIR/$PRODUCT_NAME.app"
mkdir -p "$PAYLOAD_DIR"
cp -R -X "$BUILT_APP" "$PACKAGED_APP"
if ! cmp -s "$BUILT_INFO" "$PACKAGED_APP/Info.plist"; then
  echo "ERROR: copied app Info.plist differs from the fresh build" >&2
  exit 1
fi

# File-provider workspaces can attach Finder metadata to copied bundles. Those
# attributes are not part of Eagle and can make downstream signing fail.
xattr -cr "$PACKAGED_APP" 2>/dev/null || true

codesign --remove-signature "$PACKAGED_APP" 2>/dev/null || true

# CODE_SIGNING_ALLOWED=NO deliberately leaves embedded Mach-O files unsigned.
# A direct device install then fails in dyld before Eagle can launch. Sign and
# verify every embedded executable before signing the main binary and zipping
# the payload. Sideloading tools may replace these ad-hoc signatures later.
EMBEDDED_BINARIES=(
  "$PACKAGED_APP/Frameworks/libxpf.dylib"
)

for binary in "${EMBEDDED_BINARIES[@]}"; do
  if [ ! -f "$binary" ]; then
    echo "ERROR: expected embedded binary was not produced: $binary" >&2
    exit 1
  fi
  require_arm64e_slice "$binary"
  codesign --remove-signature "$binary" 2>/dev/null || true
  codesign --force --sign - --timestamp=none "$binary"
  codesign --verify --strict --verbose=2 "$binary"
done

codesign \
  --force \
  --sign - \
  --entitlements "$PROJECT_ROOT/Config/Eagle.entitlements" \
  --generate-entitlement-der \
  --timestamp=none \
  "$PACKAGED_APP"
codesign --verify --deep --strict --verbose=2 "$PACKAGED_APP"

STAGED_IPA="$STAGING_DIR/$PRODUCT_NAME.ipa"
(cd "$STAGING_DIR" && /usr/bin/zip -qryX "$STAGED_IPA" Payload)
if ! /usr/bin/unzip -tq "$STAGED_IPA"; then
  echo "ERROR: IPA ZIP failed integrity verification" >&2
  exit 1
fi
if ! /usr/bin/unzip -p "$STAGED_IPA" "Payload/$PRODUCT_NAME.app/Info.plist" |
     cmp -s "$PACKAGED_APP/Info.plist" -; then
  echo "ERROR: IPA does not contain the freshly packaged app identity" >&2
  exit 1
fi

# TMPDIR may be on another volume. Copy into a unique file in build/ and
# verify that copy before the same-directory rename replaces the previous IPA.
FINAL_TEMP_IPA=$(mktemp "$BUILD_DIR/.$PRODUCT_NAME.ipa.XXXXXX")
cp "$STAGED_IPA" "$FINAL_TEMP_IPA"
chmod 644 "$FINAL_TEMP_IPA"
if ! /usr/bin/unzip -tq "$FINAL_TEMP_IPA"; then
  echo "ERROR: copied IPA ZIP failed integrity verification" >&2
  exit 1
fi
if ! /usr/bin/unzip -p "$FINAL_TEMP_IPA" "Payload/$PRODUCT_NAME.app/Info.plist" |
     cmp -s "$PACKAGED_APP/Info.plist" -; then
  echo "ERROR: copied IPA does not contain the freshly packaged app identity" >&2
  exit 1
fi
mv -f "$FINAL_TEMP_IPA" "$BUILD_DIR/$PRODUCT_NAME.ipa"
FINAL_TEMP_IPA=""

echo "Eagle IPA: $BUILD_DIR/$PRODUCT_NAME.ipa"
