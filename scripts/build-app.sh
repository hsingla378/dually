#!/bin/bash
# Builds Mezzo.app into .build/app/.
#
#   scripts/build-app.sh                 release build for this Mac's architecture, ad-hoc signed
#   scripts/build-app.sh --universal     arm64 + x86_64
#   scripts/build-app.sh --debug         debug build (faster to compile, slower audio code)
#   MEZZO_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/build-app.sh --universal
#                                        signs with hardened runtime and a timestamp, ready to notarize
#
# Ad-hoc builds carry an explicit designated requirement (the bundle identifier only), so a System
# Audio Recording grant survives rebuilds while developing. Ad-hoc builds are not notarized:
# Gatekeeper blocks them on other Macs unless the user explicitly allows them.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
UNIVERSAL=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --universal) UNIVERSAL=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

VERSION=$(tr -d '[:space:]' < VERSION)
BUILD=${MEZZO_BUILD_NUMBER:-1}
BUNDLE_ID=org.mezzo.Mezzo
OUT=.build/app
APP=$OUT/Mezzo.app

if [[ $UNIVERSAL == 1 ]]; then
  for arch in arm64 x86_64; do
    swift build -c "$CONFIG" --product Mezzo --triple "$arch-apple-macosx14.2" --scratch-path ".build/$arch"
  done
  BINARIES=(".build/arm64/$CONFIG/Mezzo" ".build/x86_64/$CONFIG/Mezzo")
else
  swift build -c "$CONFIG" --product Mezzo
  BINARIES=(".build/$CONFIG/Mezzo")
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [[ ${#BINARIES[@]} -gt 1 ]]; then
  lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/Mezzo"
else
  cp "${BINARIES[0]}" "$APP/Contents/MacOS/Mezzo"
fi
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Tools/Mezzo-Info.plist > "$APP/Contents/Info.plist"
cp Tools/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
for f in LICENSE THIRD_PARTY_NOTICES.md; do
  [[ -f $f ]] && cp "$f" "$APP/Contents/Resources/"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -n "${MEZZO_SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --entitlements Tools/Mezzo.entitlements \
    --sign "$MEZZO_SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - --identifier "$BUNDLE_ID" \
    -r="designated => identifier \"$BUNDLE_ID\"" --entitlements Tools/Mezzo.entitlements "$APP"
fi
codesign --verify --strict "$APP"
echo "$APP ($VERSION build $BUILD, $(lipo -archs "$APP/Contents/MacOS/Mezzo"))"
