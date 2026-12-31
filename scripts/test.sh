#!/bin/bash
# Runs the tests of QuorumCore on a Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
args=() # read as ${args[@]+…}: the bash 3.2 of macOS takes an empty array for an unset one
# With an older SDK than the tools, the Command Line Tools do not find their own test library.
if [ -z "${DEVELOPER_DIR:-}" ]; then
  tools=/Library/Developer/CommandLineTools/Library/Developer
  args=(-Xswiftc "-F$tools/Frameworks" -Xlinker "-F$tools/Frameworks" -Xlinker -rpath -Xlinker "$tools/Frameworks" -Xlinker -rpath -Xlinker "$tools/usr/lib")
fi
xcrun swift test --build-system native --sdk "$SDKROOT" ${args[@]+"${args[@]}"} "$@"
