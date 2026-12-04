#!/bin/bash
# Builds dually-lab and wraps it in a minimal app bundle so macOS attributes permission prompts
# (System Audio Recording, Microphone) to "Dually Lab" instead of the terminal that launched it.
# The ad-hoc signature carries an explicit designated requirement (identifier only) so a TCC
# grant survives rebuilds during development.
set -euo pipefail
cd "$(dirname "$0")/.."
# DUALLY_LAB_CONFIG=release for performance measurements (the DSP is far slower in debug).
CONFIG=${DUALLY_LAB_CONFIG:-debug}
swift build -c "$CONFIG" --product dually-lab
L=.build/lab/DuallyLab.app
rm -rf "$L"; mkdir -p "$L/Contents/MacOS"
cp ".build/$CONFIG/dually-lab" "$L/Contents/MacOS/"
cp Tools/DuallyLab-Info.plist "$L/Contents/Info.plist"
codesign --force --sign - --identifier io.github.hsingla378.dually.lab -r='designated => identifier "io.github.hsingla378.dually.lab"' "$L"
echo "$L"
