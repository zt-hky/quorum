#!/bin/bash
# Builds the iPhone app with Xcode.
#   scripts/ios.sh screens <folder>   builds for the simulator and takes a picture of each page; QUORUM_TRY=1 also runs the real models there
#   scripts/ios.sh install <team>     builds for the connected iPhone, signs with that team and installs
# A free Apple Account is a team too. What it signs opens for seven days; installing again gives seven more and keeps the meetings.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/detector.sh
work=.build/ios
xcode=(xcodebuild -project ios/Quorum.xcodeproj -scheme Quorum -derivedDataPath "$work" -skipPackagePluginValidation -quiet)

case ${1:-} in
  screens)
    out=$2
    mkdir -p "$out"
    touch "$out/begun"
    phone=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for r, ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if "iPhone" in d["name"]]
best = [d for d in phones if "Pro Max" in d["name"]] or phones
print(best[-1]["udid"])')
    "${xcode[@]}" -configuration Debug -destination "id=$phone" build
    app=$work/Build/Products/Debug-iphonesimulator/Quorum.app
    xcrun simctl bootstatus "$phone" -b >/dev/null
    xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
    xcrun simctl install "$phone" "$app"
    xcrun simctl privacy "$phone" grant microphone vn.io.kyng.quorum.ios
    # The first launch on a fresh simulator takes longer than a picture waits.
    SIMCTL_CHILD_QUORUM_ROOT=demo SIMCTL_CHILD_QUORUM_SCREEN=empty xcrun simctl launch --terminate-running-process "$phone" vn.io.kyng.quorum.ios >/dev/null
    sleep 15
    for look in light dark; do
      xcrun simctl ui "$phone" appearance $look
      for screen in home small empty tasks search minutes transcript notes write recording settings ai prompts models outputs sync send tour working problem; do
        SIMCTL_CHILD_QUORUM_ROOT=demo SIMCTL_CHILD_QUORUM_SCREEN=$screen xcrun simctl launch --terminate-running-process "$phone" vn.io.kyng.quorum.ios \
          -AppleLanguages "(vi)" -AppleLocale vi_VN >/dev/null
        sleep 4
        xcrun simctl io "$phone" screenshot "$out/$screen-$look.png" >/dev/null 2>&1
      done
    done
    # The Live Activity: every state of the Lock Screen on a page, then the Dynamic Island small and, after an alert, open.
    SIMCTL_CHILD_QUORUM_ROOT=demo SIMCTL_CHILD_QUORUM_SCREEN=island xcrun simctl launch --terminate-running-process "$phone" vn.io.kyng.quorum.ios \
      -AppleLanguages "(vi)" -AppleLocale vi_VN >/dev/null
    sleep 4
    xcrun simctl io "$phone" screenshot "$out/island-lock.png" >/dev/null 2>&1
    xcrun simctl launch "$phone" com.apple.springboard >/dev/null
    sleep 4
    xcrun simctl io "$phone" screenshot --mask=black "$out/island-small.png" >/dev/null 2>&1
    for i in 1 2 3 4 5 6 7; do
      sleep 2
      xcrun simctl io "$phone" screenshot --mask=black "$out/island-$i.png" >/dev/null 2>&1
    done
    # The largest text anybody can choose.
    xcrun simctl ui "$phone" content_size accessibility-extra-extra-extra-large
    for screen in home tasks search minutes transcript write recording settings send tour working; do
      SIMCTL_CHILD_QUORUM_ROOT=demo SIMCTL_CHILD_QUORUM_SCREEN=$screen xcrun simctl launch --terminate-running-process "$phone" vn.io.kyng.quorum.ios \
        -AppleLanguages "(vi)" -AppleLocale vi_VN >/dev/null
      sleep 4
      xcrun simctl io "$phone" screenshot "$out/$screen-large.png" >/dev/null 2>&1
    done
    xcrun simctl ui "$phone" content_size large
    if [ -n "${QUORUM_TRY:-}" ]; then
      SIMCTL_CHILD_QUORUM_ROOT=demo SIMCTL_CHILD_QUORUM_SCREEN=try timeout 900 xcrun simctl launch --console-pty --terminate-running-process "$phone" vn.io.kyng.quorum.ios | tee "$out/try.txt" || true
    fi
    # The Mac app leaves its reports in the same place.
    find ~/Library/Logs/DiagnosticReports -name 'Quorum*.ips' -newer "$out/begun" -exec cp {} "$out/" \; 2>/dev/null || true
    ;;
  install)
    team=$2
    phone=$(xcrun devicectl list devices -j /dev/stdout 2>/dev/null | python3 -c '
import json, sys
text = sys.stdin.read()
devices = json.loads(text[text.index("{"):])["result"]["devices"]
print(next(d["hardwareProperties"]["udid"] for d in devices if d["hardwareProperties"].get("deviceType") == "iPhone"))')
    "${xcode[@]}" -configuration Release -destination "id=$phone" -allowProvisioningUpdates -allowProvisioningDeviceRegistration DEVELOPMENT_TEAM="$team" build
    xcrun devicectl device install app --device "$phone" "$work/Build/Products/Release-iphoneos/Quorum.app"
    ;;
  *) sed -n 2,6p "$0"; exit 2 ;;
esac
