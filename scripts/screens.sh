#!/bin/bash
# Has a debug build in dist/ draw its screens from the sample meetings in Tests/Demo. Usage: scripts/screens.sh <folder>
set -euo pipefail
cd "$(dirname "$0")/.."
out=$1
work=$(mktemp -d)
# The screens are drawn on a Retina display that is there for as long as retina.m runs.
clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/retina.m -o "$work/retina"
"$work/retina" &
trap 'kill %1' EXIT
sleep 6
for language in en vi; do
  cp -R "Tests/Demo/$language" "$work/demo-$language"
  open -g -n -W dist/Quorum.app \
    --env QUORUM_ROOT="$work/demo-$language" --env QUORUM_SNAPSHOT="$out/$language" \
    --env TZ=Asia/Ho_Chi_Minh --args -AppleLanguages "($language)" -AppleShowScrollBars WhenScrolling
done
for language in en vi; do sips -g pixelWidth "$out/$language/minutes.png" | grep "pixelWidth: 2360"; done
