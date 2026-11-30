#!/bin/zsh
# Builds Leaf for the Mac (Release, ad-hoc signed), with the leaf command inside it, and installs them to /Applications
# and ~/.local/bin. Extra arguments go to xcodebuild, such as NOTEBOOK_BUNDLE_IDENTIFIER=com.example.Leaf.
# Usage: Tools/build.sh [--no-install] [build settings]
set -eu
cd "${0:A:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
install=true
[[ ${1:-} == --no-install ]] && { install=false; shift; }

app=build/Build/Products/Release/Leaf.app
rm -rf $app
xcodebuild -project Notebook.xcodeproj -scheme Notebook -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build CODE_SIGN_IDENTITY=- "$@" build 2>&1 \
  | grep -E 'error:|BUILD (SUCCEEDED|FAILED)' || true
[[ -x $app/Contents/Helpers/leaf ]] || { echo "build failed"; exit 1; }

$install || exit 0
pkill -x Leaf 2>/dev/null && sleep 0.5 || true
rm -rf /Applications/Leaf.app
cp -R $app /Applications/
mkdir -p "$HOME/.local/bin"
rm -f "$HOME/.local/bin/leaf"
cp $app/Contents/Helpers/leaf "$HOME/.local/bin/leaf"
echo "installed /Applications/Leaf.app and ~/.local/bin/leaf"
