#!/bin/zsh
# Builds Leaf (Tools/build.sh) and packs it for people to download: build/release/Leaf-<version>.dmg, a window with Leaf
# and Applications to drag it onto (Tools/dmg), and the image's SHA-256 next to it. Ad-hoc signed and not notarized, as
# there is no Developer ID: the first launch goes through Privacy & Security's Open Anyway. Extra arguments go to
# xcodebuild, such as NOTEBOOK_BUNDLE_IDENTIFIER=com.example.Leaf for a copy that doesn't share the real app's settings.
# Usage: Tools/release.sh [build settings]
set -eu
cd "${0:A:h}/.."
Tools/build.sh --no-install "$@"
app=build/Build/Products/Release/Leaf.app
codesign --verify --deep --strict $app
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' $app/Contents/Info.plist)

stage=$(mktemp -d)
trap 'rm -rf $stage' EXIT
ditto $app $stage/Leaf.app
ln -s /Applications $stage/Applications
cp Tools/dmg/DS_Store $stage/.DS_Store

mkdir -p build/release
dmg=build/release/Leaf-$version.dmg
rm -f $dmg
hdiutil create -quiet -volname Leaf -srcfolder $stage -format ULMO $dmg
(cd build/release && shasum -a 256 ${dmg:t} > ${dmg:t}.sha256)
echo "$dmg $(du -h $dmg | cut -f1)"
cat $dmg.sha256
