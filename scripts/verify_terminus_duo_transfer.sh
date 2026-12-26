#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

xcrun clang -std=c11 -Wall -Wextra -Werror \
    -I "$root/EagleSources/TerminusRemote" \
    "$root/EagleSources/TerminusRemote/EagleTerminusDuoTransfer.c" \
    "$root/scripts/verify_terminus_duo_transfer.c" \
    -o "$temporary/verify-duo-transfer"
"$temporary/verify-duo-transfer"

sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun clang -target arm64e-apple-ios15.0 -isysroot "$sdk" \
    -std=c11 -Wall -Wextra -Werror -fsyntax-only \
    "$root/EagleSources/TerminusRemote/EagleTerminusDuoTransfer.c"
