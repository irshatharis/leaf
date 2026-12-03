#!/bin/zsh
# Builds the iPhone app in Release and installs it.
#   --simulator  builds for the Simulator (build/ios-sim), for Tools/measure-ios.sh and trying it out.
#   default      builds for the iPhone connected by cable or on the same network, signed with your Apple ID's personal
#                team, and installs it there. A free account's apps stop opening after 7 days: run this again then.
# Your team is read from Xcode (Settings > Accounts, add your Apple ID once). Set LEAF_TEAM to choose another.
set -eu
cd "${0:A:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

if [[ ${1:-} == --simulator ]]; then
  xcodebuild -project Notebook.xcodeproj -scheme Notebook -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios-sim build -quiet
  echo "Built build/ios-sim/Build/Products/Release-iphonesimulator/Leaf.app"
  exit
fi

team=${LEAF_TEAM:-$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null \
  | sed -nE 's/.*teamID = ([A-Z0-9]{10});.*/\1/p' | head -1)}
if [[ -z $team ]]; then
  echo "No team: open Xcode > Settings > Accounts and add your Apple ID, or set LEAF_TEAM." >&2
  exit 1
fi
device=$(xcrun devicectl list devices --hide-default-columns --columns Identifier --hide-headers 2>/dev/null | head -1 | tr -d ' ')
if [[ -z $device ]]; then
  echo "No iPhone found: connect it with a cable, unlock it and trust this Mac." >&2
  exit 1
fi

xcodebuild -project Notebook.xcodeproj -scheme Notebook -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/ios-device \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM=$team CODE_SIGN_STYLE=Automatic build -quiet
xcrun devicectl device install app --device $device build/ios-device/Build/Products/Release-iphoneos/Leaf.app
echo "Installed on your iPhone. The first time, trust the developer in Settings > General > VPN & Device Management."
