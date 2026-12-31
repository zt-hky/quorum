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
# Each run starts with the sample meetings alone: the pages make up more of them along the way.
for language in en vi; do
  for part in main setup; do
    for look in light dark; do
      cp -R "Tests/Demo/$language" "$work/demo-$language-$part-$look"
      open -g -n -W dist/Quorum.app \
        --env QUORUM_ROOT="$work/demo-$language-$part-$look" --env QUORUM_SNAPSHOT="$out/$language" --env QUORUM_SNAPSHOT_ONLY=$part \
        --env QUORUM_LOOK=$look --env TZ=Asia/Ho_Chi_Minh --args -AppleLanguages "($language)" -AppleShowScrollBars WhenScrolling
    done
  done
done
# `open` does not tell when the app crashed on the way.
cp ~/Library/Logs/DiagnosticReports/Quorum-*.ips "$out" 2>/dev/null || true
for language in en vi; do
  sips -g pixelWidth "$out/$language/minutes.png" | grep "pixelWidth: 2360"
  ls "$out/$language/settings-general.png"
done
