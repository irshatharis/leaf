#!/bin/zsh
# Builds the iPhone app in Release and installs it.
#   --simulator  builds for the Simulator (build/ios-sim), for Tools/measure-ios.sh and trying it out.
#   default      builds for the iPhone connected by cable or on the same network, signed with your Apple ID's personal
#                team, and installs it there. A free account's apps stop opening after 7 days: run this again then.
# Your team is read from your Apple Development certificate (Xcode > Settings > Apple Accounts, add your Apple ID, then
# Manage Certificates… > + > Apple Development, once). Set LEAF_TEAM to choose another.
set -eu
cd "${0:A:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

if [[ ${1:-} == --simulator ]]; then
  xcodebuild -project Notebook.xcodeproj -scheme Notebook -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios-sim build -quiet
  echo "Built build/ios-sim/Build/Products/Release-iphonesimulator/Leaf.app"
  exit
fi

team=${LEAF_TEAM:-$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
  | openssl x509 -noout -subject 2>/dev/null | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p' | head -1)}
if [[ -z $team ]]; then
  echo "No team: in Xcode > Settings > Apple Accounts, choose Manage Certificates… > + > Apple Development, or set LEAF_TEAM." >&2
  exit 1
fi
list=$(mktemp)
xcrun devicectl list devices --json-output $list >/dev/null 2>&1 || true
device=$(python3 -c "
import json,sys
for d in json.load(open(sys.argv[1]))['result']['devices']:
    if d['hardwareProperties'].get('reality') == 'physical' and d['hardwareProperties'].get('platform') == 'iOS':
        print(d['hardwareProperties']['udid']); break
" $list 2>/dev/null)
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
