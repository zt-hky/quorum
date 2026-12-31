# Sourced by the other scripts: picks the newest toolchain that can build the app.
xcode=/Applications/Xcode.app/Contents/Developer
if [ -z "${DEVELOPER_DIR:-}" ] && DEVELOPER_DIR=$xcode xcrun swift --version >/dev/null 2>&1; then export DEVELOPER_DIR=$xcode; fi
# From macOS 27 on, SwiftUI needs a compiler plugin that only Xcode has. Without Xcode the newest SDK before that is used.
sdk=$(xcrun --show-sdk-path)
if [ -z "${DEVELOPER_DIR:-}" ] && ! find /Library/Developer/CommandLineTools/usr/lib/swift -name '*SwiftUIMacros*' | grep -q .; then
  sdk=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk | sort -V | tail -1)
fi
export SDKROOT=$sdk
echo "$(xcrun swift --version 2>&1 | head -1), $(basename "$(readlink -f "$sdk")")"
