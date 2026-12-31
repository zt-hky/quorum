#!/bin/bash
# Makes the pictures of the documentation (docs/images) from the screens that scripts/screens.sh drew. Usage: scripts/pictures.sh <folder>
# Needs ffmpeg. The screens are drawn on a Mac with an unlocked screen, else without the glass:
#   scripts/build-app.sh --debug && scripts/screens.sh /tmp/screens
# The dark windows of that run list meetings that the other pages made up along the way. For clean ones, draw the four dark windows
# again on their own, and then make the pictures:
#   clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/retina.m -o /tmp/retina && { /tmp/retina & sleep 6; }
#   for l in en vi; do
#     work=$(mktemp -d)/demo && cp -R Tests/Demo/$l "$work"
#     open -g -n -W dist/Quorum.app --env QUORUM_ROOT="$work" --env QUORUM_SNAPSHOT=/tmp/screens/$l --env QUORUM_LOOK=dark \
#       --env QUORUM_ONLY=home,minutes,transcript,inspector --env TZ=Asia/Ho_Chi_Minh --args -AppleLanguages "($l)" -AppleShowScrollBars WhenScrolling
#   done; kill %1
#   scripts/pictures.sh /tmp/screens
# A debug run keeps its settings. If a language was chosen in one, run `defaults delete vn.io.kyng.quorum.debug settings` first.
set -euo pipefail
cd "$(dirname "$0")/.."
in=$1
out=docs/images
mkdir -p "$out"

# Few colours are enough for a user interface and make the files small.
palette='split[a][b];[a]palettegen=reserve_transparent=1:stats_mode=single[p];[b][p]paletteuse=new=1:dither=none'

# A window, 1600 pixels wide.
window() { ffmpeg -v error -y -i "$1" -vf "scale=1600:-2:flags=lanczos,$palette" -frames:v 1 -update 1 "$2"; }

# The floating panel in a few of its states, cut from the two sheets of the panel and put side by side on their background.
# The numbers are where the panels stand on those sheets.
panel() {
  ffmpeg -v error -y -i "$1/panel-open-plain$3.png" -i "$1/panel-plain$3.png" -filter_complex "
    [1]split=5[bg][b][c][d][e];
    [bg]crop=10:10:2000:1500,scale=1560:1000:flags=neighbor[canvas];
    [0]crop=696:954:24:68[open];
    [b]crop=777:150:24:145[card];
    [c]crop=564:104:858:310[pill];
    [d]crop=613:224:858:615[ended];
    [e]crop=777:120:24:905[ready];
    [canvas][open]overlay=24:20[x1];
    [x1][card]overlay=750:105[x2];
    [x2][pill]overlay=750:301[x3];
    [x3][ended]overlay=750:451[x4];
    [x4][ready]overlay=750:721,scale=1400:-2:flags=lanczos,$palette" -frames:v 1 -update 1 "$2"
}

for language in en vi; do
  # English pictures have the plain name, Vietnamese ones end in -vi.
  tail=; [ $language = en ] || tail=-vi
  for look in '' -dark; do
    for name in home minutes transcript inspector; do window "$in/$language/$name$look.png" "$out/$name$tail$look.png"; done
    panel "$in/$language" "$out/panel$tail$look.png" "$look"
  done
done
ls -l "$out"
