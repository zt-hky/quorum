#!/bin/bash
# Builds the app and packs it as dist/Quorum-<version>.dmg, to hand to others.
set -euo pipefail
cd "$(dirname "$0")/.."
# Starts with an empty dist/Quorum.app, so nothing but the app and the shortcut gets in.
scripts/build-app.sh
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
rm -rf dist/dmg
mkdir dist/dmg
cp -R dist/Quorum.app dist/dmg/
ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -ov -volname Quorum -srcfolder dist/dmg -format ULFO "dist/Quorum-$version.dmg"
rm -rf dist/dmg
echo "packed dist/Quorum-$version.dmg"
