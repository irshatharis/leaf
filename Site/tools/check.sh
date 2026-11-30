#!/bin/zsh
# Checks a deployed copy of the site and screenshots each page in light and dark at desktop and phone width.
# Usage: Site/tools/check.sh <base url> [screenshot folder]
set -eu
base=${1:?usage: check.sh <base url> [screenshot folder]}
out=${2:-$(mktemp -d)}
deps=${TMPDIR:-/tmp}/leaf-site-check
[[ -d $deps/node_modules/puppeteer-core ]] || npm install --silent --prefix "$deps" puppeteer-core@25.17.0 >/dev/null
cp "${0:A:h}/check.mjs" "$deps/check.mjs"
node "$deps/check.mjs" "${base%/}" "$out"
echo "screenshots in $out"
