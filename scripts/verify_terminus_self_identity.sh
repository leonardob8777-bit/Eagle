#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/eagle-terminus-self.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun clang -std=c11 -Wall -Wextra -Werror \
  -I "$project_root/EagleSources/TerminusIdentity" \
  "$project_root/scripts/verify_terminus_self_identity.c" \
  "$project_root/EagleSources/TerminusIdentity/EagleTerminusSelfIdentityCore.c" \
  -o "$test_dir/identity-check"

"$test_dir/identity-check"
