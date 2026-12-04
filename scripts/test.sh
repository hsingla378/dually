#!/bin/bash
# Runs the test suite. With only the Command Line Tools installed (no Xcode), SwiftPM doesn't add
# the Swift Testing framework search paths, so add them here. With full Xcode this is a no-op.
set -euo pipefail
cd "$(dirname "$0")/.."
EXTRA=()
CLT=/Library/Developer/CommandLineTools/Library/Developer
if [[ "$(xcode-select -p)" == /Library/Developer/CommandLineTools* && -d "$CLT/Frameworks/Testing.framework" ]]; then
  EXTRA=(-Xswiftc -F"$CLT/Frameworks" -Xlinker -rpath -Xlinker "$CLT/Frameworks" -Xlinker -rpath -Xlinker "$CLT/usr/lib")
fi
# ${EXTRA[@]+...}: macOS's bash 3.2 treats an empty array as unset under `set -u`.
swift test ${EXTRA[@]+"${EXTRA[@]}"} "$@"
