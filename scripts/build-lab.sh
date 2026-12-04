#!/bin/bash
# Builds mezzo-lab and wraps it in a minimal app bundle so macOS attributes permission prompts
# (System Audio Recording, Microphone) to "Mezzo Lab" instead of the terminal that launched it.
# The ad-hoc signature carries an explicit designated requirement (identifier only) so a TCC
# grant survives rebuilds during development.
set -euo pipefail
cd "$(dirname "$0")/.."
# MEZZO_LAB_CONFIG=release for performance measurements (the DSP is far slower in debug).
CONFIG=${MEZZO_LAB_CONFIG:-debug}
swift build -c "$CONFIG" --product mezzo-lab
L=.build/lab/MezzoLab.app
rm -rf "$L"; mkdir -p "$L/Contents/MacOS"
cp ".build/$CONFIG/mezzo-lab" "$L/Contents/MacOS/"
cp Tools/MezzoLab-Info.plist "$L/Contents/Info.plist"
codesign --force --sign - --identifier org.mezzo.lab -r='designated => identifier "org.mezzo.lab"' "$L"
echo "$L"
