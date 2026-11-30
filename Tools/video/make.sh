#!/bin/zsh
# Makes Leaf's product video: builds this checkout's Leaf under its own bundle id, records it on a made-up vault,
# narrates with cached Aura-2 clips, composes, and checks the result. Outputs build/video/leaf.mp4, poster.jpg,
# leaf.vtt, sheet.png and lines.png.
# Usage: Tools/video/make.sh [--draft]
#   --draft  records in-app snapshots of the Debug build instead of the screen (for a locked Mac); not for release.
set -eu
cd "${0:A:h}/../.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
out=build/video
config=Release record=record
[[ ${1:-} == --draft ]] && config=Debug record=record-remote

xcodebuild -project Notebook.xcodeproj -scheme Notebook -configuration $config -destination 'platform=macOS' \
  -derivedDataPath $out/dd CODE_SIGN_IDENTITY=- PRODUCT_BUNDLE_IDENTIFIER=com.irshath.Leaf.video build 2>&1 \
  | grep -E 'error:|BUILD (SUCCEEDED|FAILED)' || true
[[ -d $out/dd/Build/Products/$config/Leaf.app ]] || { echo "build failed"; exit 1; }

mkdir -p $out/bin
xcrun swiftc -O -o $out/bin/leaf Tools/leaf.swift
xcrun swiftc -O -o $out/bin/windowid Tools/windowid.swift
for tool in wincap compose appicon ocr; do
  xcrun swiftc -O -swift-version 5 -o $out/bin/$tool Tools/video/$tool.swift
done

python3 -I Tools/video/film.py plan $record audio captions render verify
