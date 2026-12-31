#!/bin/bash
# Builds Quorum.app on a Mac. Usage: scripts/build-app.sh [--debug] [--install]
# Uses Xcode when its license is accepted, else the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

config=release install=
for arg in "$@"; do
  case $arg in
    --debug) config=debug ;;
    --install) install=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

source scripts/toolchain.sh

vad=Resources/silero-vad-v6.2-F32.gguf
if [ ! -f "$vad" ]; then
  curl -fsSL -o "$vad.part" https://huggingface.co/handy-computer/silero-vad-v6.2-gguf/resolve/main/silero-vad-v6.2-F32.gguf
  mv "$vad.part" "$vad"
fi
echo "0d871a800c420fdd5d1b17a3aea4296d1c39608f0ff4a9295eb76457eb1c88e6  $vad" | shasum -a 256 -c - >/dev/null

voice=Resources/Voiceprint
if ! (cd "$voice" && shasum -a 256 -c SHA256SUMS) >/dev/null 2>&1; then
  while read -r _ file; do
    mkdir -p "$voice/$(dirname "$file")"
    curl -fsSL -o "$voice/$file" "https://huggingface.co/FluidInference/speaker-diarization-coreml/resolve/7eab74f3463c736418d0eb10296261ae581146c9/$file"
  done <"$voice/SHA256SUMS"
  (cd "$voice" && shasum -a 256 -c SHA256SUMS) >/dev/null
fi

# The Command Line Tools 27.3 ship a broken copy of the new build system; the native one works with them and with Xcode.
build=(xcrun swift build --build-system native --sdk "$SDKROOT" -c "$config")
"${build[@]}"
bin=$("${build[@]}" --show-bin-path)

app=dist/Quorum.app
rm -rf dist/Quorum.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/Quorum" "$bin/quorum-mcp" "$app/Contents/MacOS/"
cp -R "$bin/CTranscribe.framework" "$app/Contents/Frameworks/"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/Quorum" 2>/dev/null
cp -R extension "$app/Contents/Resources/MeetExtension"
cp Resources/Info.plist "$app/Contents/"
cp "$vad" Resources/AppIcon.icns Resources/Assets.car Vendor/TranscribeCpp/THIRD-PARTY-LICENSES.md "$app/Contents/Resources/"
cp -R Resources/Localization/*.lproj "$app/Contents/Resources/"
mkdir "$app/Contents/Resources/Voiceprint"
cp -R "$voice"/*.mlmodelc "$voice/LICENSE.md" "$app/Contents/Resources/Voiceprint/"
cp -R Resources/SelfCheck "$app/Contents/Resources/"
mkdir "$app/Contents/Resources/FluidAudio"
cp Vendor/FluidAudio/LICENSE Vendor/FluidAudio/NOTICE "$app/Contents/Resources/FluidAudio/"

# No Apple Developer certificate: ad-hoc signature. The requirement names the app instead of this exact build, so microphone and
# system audio permissions survive an update.
codesign --force --sign - "$app/Contents/Frameworks/CTranscribe.framework"
codesign --force --sign - --identifier vn.io.kyng.quorum.mcp "$app/Contents/MacOS/quorum-mcp"
codesign --force --sign - --identifier vn.io.kyng.quorum -r='designated => identifier "vn.io.kyng.quorum"' "$app"
codesign --verify --strict "$app"

if [ -n "$install" ]; then
  mkdir -p ~/Applications
  osascript -e 'if application id "vn.io.kyng.quorum" is running then tell application id "vn.io.kyng.quorum" to quit' >/dev/null 2>&1 || true
  rm -rf ~/Applications/Quorum.app
  cp -R "$app" ~/Applications/
  echo "installed ~/Applications/Quorum.app"
else
  echo "built $app"
fi
