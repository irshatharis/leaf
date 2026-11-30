#!/bin/zsh
# Takes the site's screenshots from a Leaf build on the made-up demo vault, in light and dark, into Site/media.
# Usage: Site/tools/screenshots.sh <Leaf.app>
# The build must have its own bundle id, as in Tools/build.sh with NOTEBOOK_BUNDLE_IDENTIFIER=com.irshath.Leaf.site,
# so it shares no settings with the Leaf you use. It shows on screen for about 20 seconds in all.
set -eu
app=${1:?usage: screenshots.sh <Leaf.app>}
app=${app:A}
here=${0:A:h}
media=$here/../media
id=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Contents/Info.plist")
[[ $id == com.irshath.Leaf ]] && { echo "refusing: $app is the real Leaf; build one with its own bundle id"; exit 1; }

work=$(mktemp -d)
xcrun swiftc -O -o "$work/drive" "$here/drive.swift"
drive=$work/drive

# One key: keycode and modifiers. D 2, R 15, K 40, P 35, B 11, Escape 53, Return 36, Down 125.
key() { "$drive" key "$pid" "$@"; sleep 0.8; }

shoot() { # name appearance
  local window
  window=$("$drive" window "$pid")
  screencapture -x -o -l"$window" "$work/$1-$2.png"
  cwebp -quiet -q 84 -resize 1600 0 "$work/$1-$2.png" -o "$media/$1-$2.webp"
}

run() { # appearance: light or dark
  local vault=$work/$1/Notes
  mkdir -p "$work/$1"
  ditto "$here/demo-vault" "$vault"
  mv "$vault/Daily Notes/TODAY.md" "$vault/Daily Notes/$(date +%F).md"

  # The same start every run: this build's own settings only, never the Leaf you use.
  defaults delete "$id" 2>/dev/null || true
  local style=(-NSRequiresAquaSystemAppearance YES)
  [[ $1 == dark ]] && style=(-NSRequiresAquaSystemAppearance NO -AppleInterfaceStyle Dark)
  open -g -n -a "$app" --args -NotebookLibrary "$vault" -NotebookLibraryName Notes "${style[@]}"
  pid=""
  for _ in {1..40}; do
    pid=$(pgrep -f "^$app/Contents/MacOS/" | head -1 || true)
    [[ -n $pid ]] && "$drive" window "$pid" >/dev/null 2>&1 && break
    sleep 0.25
  done
  [[ -n $pid ]] || { echo "Leaf did not open a window"; exit 1; }
  sleep 1.5

  key 2 cmd,shift; key 11 cmd,shift; key 125 cmd; shoot daily "$1"
  key 15 cmd,shift; shoot todos "$1"
  key 40 cmd; sleep 0.4; shoot palette "$1"; key 53
  key 35 cmd; "$drive" type "$pid" "Kitchen"; sleep 0.6; key 36; key 11 cmd,shift; shoot outline "$1"

  kill "$pid"
  while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
}

mkdir -p "$media"
run light
run dark
[[ -f $media/poster.jpg ]] || ffmpeg -loglevel error -i "$work/daily-light.png" -vf scale=1600:-2 -q:v 5 "$media/poster.jpg"
echo "raw captures in $work"
ls -l "$media"
