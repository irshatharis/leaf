#!/bin/zsh
# Deploys the site to Cloudflare Workers as static assets and prints its URL.
# Usage: Site/deploy.sh [--dry-run]
# Before it uploads, it checks every file is under Cloudflare's 25 MiB limit and, when downloads/Leaf.dmg is there,
# that the pages name the DMG's version and macOS. It lists the text still waiting on a fact (data-confirm).
set -eu
cd "${0:A:h}"
wrangler=(npx --yes wrangler@4.162.0)
account=c2e2f72ef84bde8153ab9f92af180db5
pages=(*.html)

big=$(find . -type f -size +25M -not -path './tools/*' -not -path './.wrangler/*')
[[ -z $big ]] || { echo "over Cloudflare's 25 MiB limit per file: $big"; exit 1; }

if [[ -f downloads/Leaf.dmg ]]; then
  mnt=$(mktemp -d)
  hdiutil attach -nobrowse -readonly -mountpoint "$mnt" downloads/Leaf.dmg >/dev/null
  plist="$mnt/Leaf.app/Contents/Info.plist"
  version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$plist" 2>/dev/null || true)
  minimum=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$plist" 2>/dev/null || true)
  hdiutil detach "$mnt" >/dev/null
  [[ -n $version && -n $minimum ]] || { echo "no Leaf.app at the top of downloads/Leaf.dmg"; exit 1; }
  stale=$(grep -oE "(Version|Leaf) [0-9]+\.[0-9]+(\.[0-9]+)?" $pages | grep -v " $version\$" || true)
  [[ -z $stale ]] || { echo "the DMG is $version, but the pages say:"; echo "$stale"; exit 1; }
  grep -q "macOS ${minimum%%.*}+" index.html || { echo "index.html should say macOS ${minimum%%.*}+ (the DMG needs $minimum)"; exit 1; }
  sum=$(shasum -a 256 downloads/Leaf.dmg | cut -d' ' -f1)
  grep -q "$sum" download.html || echo "note: download.html doesn't show the DMG's SHA-256, $sum"
else
  echo "note: no downloads/Leaf.dmg, so the Download buttons answer 404"
fi

waiting=$(grep -oh 'data-confirm="[^"]*"' $pages | sort -u | cut -d'"' -f2 | tr '\n' ' ')
[[ -z $waiting ]] || echo "note: text still waiting on a fact: $waiting"

if [[ -z ${CLOUDFLARE_API_TOKEN:-} ]]; then
  # The cf CLI's own login; asking who is signed in renews its token when it has run out.
  cf auth whoami >/dev/null
  export CLOUDFLARE_API_TOKEN=$(python3 -I -c 'import json, os; print(json.load(open(os.path.expanduser("~/Library/Preferences/cloudflare/config/default.json")))["oauth_token"])')
fi
export CLOUDFLARE_ACCOUNT_ID=${CLOUDFLARE_ACCOUNT_ID:-$account}
"${wrangler[@]}" deploy "$@"
echo "A new version takes about a minute to reach every Cloudflare location; check it after that (tools/check.sh)."
