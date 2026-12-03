#!/bin/zsh
# Launches the iPhone app in the Simulator on a notes folder and reports, for each launch, the time from the process
# starting to its first frame and to the first frame with a note's text on screen (LaunchProbe), then the median.
# Build first: Tools/build-ios.sh --simulator.
# Usage: Tools/measure-ios.sh [folder] [runs] [device name]
set -eu
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
folder=${1:-$HOME/vaults/irsh-world}
runs=${2:-10}
device=${3:-iPhone 18 Pro}
app=${APP:-build/ios-sim/Build/Products/Release-iphonesimulator/Leaf.app}
bundle=$(defaults read "${app:A}/Info" CFBundleIdentifier)

udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
for rt, ds in json.load(sys.stdin)['devices'].items():
    for d in ds:
        if d['name'] == sys.argv[1]: print(d['udid']); sys.exit()
" "$device")
[[ -n $udid ]] || { echo "No simulator named $device" >&2; exit 1; }
xcrun simctl bootstatus $udid -b >/dev/null
xcrun simctl install $udid "$app"

# A copy, so the launches never write in the real folder (today's daily note is made in it).
copy=$(mktemp -d)/notes
cp -R "${folder:A}/" $copy

# Today's daily note opens at launch, as it does on the iPhone, in the folder DAILY_FOLDER names.
daily=$(printf '{"location":"%s","folder":"%s","format":"YYYY-MM-DD","opensOnStartup":true}' $copy ${DAILY_FOLDER:-daily-notes} | xxd -p | tr -d '\n')

frames=() notes=()
for i in $(seq $runs); do
  xcrun simctl terminate $udid $bundle 2>/dev/null || true
  out=$(mktemp)
  xcrun simctl launch --console-pty $udid $bundle -NotebookLibrary $copy -NotebookLaunchProbe YES -dailyNotes "<$daily>" > $out 2>&1 &
  launcher=$!
  for _ in $(seq 100); do grep -q "LEAF_LAUNCH note" $out && break; sleep 0.1; done
  kill $launcher 2>/dev/null || true
  frame=$(sed -nE 's/.*LEAF_LAUNCH frame ([0-9]+).*/\1/p' $out | head -1)
  note=$(sed -nE 's/.*LEAF_LAUNCH note ([0-9]+).*/\1/p' $out | head -1)
  echo "run $i: first frame ${frame:-?} ms, note on screen ${note:-never} ms"
  [[ -n $frame ]] && frames+=$frame
  [[ -n $note ]] && notes+=$note
done
xcrun simctl terminate $udid $bundle 2>/dev/null || true

median() { (( $# )) || { echo none; return }; print -l -- "$@" | sort -n | awk '{a[NR]=$1} END {if (NR) print a[int((NR+1)/2)] " ms (min " a[1] ", max " a[NR] ", n=" NR ")"; else print "none"}' }
echo "first frame: $(median $frames)"
echo "note on screen: $(median $notes)"
