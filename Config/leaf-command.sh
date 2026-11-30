#!/bin/sh
# The leaf command (Tools/leaf.swift), built into the Mac app as Contents/Helpers/leaf, for Install Command Line Tool to
# link to. Not in Contents/MacOS, where "leaf" and the app's "Leaf" would be one file on a disk that ignores case. The App
# Store build has none: a sandboxed app can't put a link in /usr/local/bin.
set -eu
[ "$PLATFORM_NAME" = macosx ] && [ "$CONFIGURATION" != AppStore ] || exit 0
mkdir -p "$(dirname "$SCRIPT_OUTPUT_FILE_0")"
xcrun --sdk macosx swiftc -O -target "arm64-apple-macos$MACOSX_DEPLOYMENT_TARGET" -o "$SCRIPT_OUTPUT_FILE_0" "$SCRIPT_INPUT_FILE_0"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --identifier "$PRODUCT_BUNDLE_IDENTIFIER.leaf" --options runtime \
    "$SCRIPT_OUTPUT_FILE_0"
