#!/bin/bash
# Packages .build/app/Dually.app (from scripts/build-app.sh) into dist/: a ZIP, a DMG with an
# Applications shortcut, and SHA256SUMS.
#
# Notarization runs only when the app is signed with a Developer ID and DUALLY_NOTARY_PROFILE names
# a notarytool keychain profile (xcrun notarytool store-credentials). Without both, the packages are
# for local use and testing: say so wherever they are shared.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=.build/app/Dually.app
[[ -d $APP ]] || { echo "Build the app first: scripts/build-app.sh" >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DIST=dist
NAME="Dually-$VERSION"
mkdir -p "$DIST"
rm -f "$DIST/$NAME.zip" "$DIST/$NAME.dmg" "$DIST/SHA256SUMS"

AUTHORITY=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)
NOTARIZE=0
if [[ $AUTHORITY == "Developer ID Application:"* && -n "${DUALLY_NOTARY_PROFILE:-}" ]]; then NOTARIZE=1; fi

if [[ $NOTARIZE == 1 ]]; then
  echo "Notarizing the app ($AUTHORITY)…"
  ditto -c -k --keepParent "$APP" "$DIST/notarize.zip"
  xcrun notarytool submit "$DIST/notarize.zip" --keychain-profile "$DUALLY_NOTARY_PROFILE" --wait
  rm "$DIST/notarize.zip"
  xcrun stapler staple "$APP"
fi

# ZIP: ditto keeps the signature, extended attributes and symlinks intact.
ditto -c -k --keepParent "$APP" "$DIST/$NAME.zip"

# DMG: the app plus a link to /Applications, compressed.
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/dually-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Dually.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Dually $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DIST/$NAME.dmg"

if [[ $NOTARIZE == 1 ]]; then
  codesign --force --timestamp --sign "${AUTHORITY}" "$DIST/$NAME.dmg"
  xcrun notarytool submit "$DIST/$NAME.dmg" --keychain-profile "$DUALLY_NOTARY_PROFILE" --wait
  xcrun stapler staple "$DIST/$NAME.dmg"
fi

(cd "$DIST" && shasum -a 256 "$NAME.zip" "$NAME.dmg" > SHA256SUMS)
cat "$DIST/SHA256SUMS"
if [[ $NOTARIZE == 1 ]]; then
  echo "Signed with $AUTHORITY and notarized."
else
  echo "Not notarized (${AUTHORITY:-ad-hoc signature}). Gatekeeper will block these on other Macs until the user allows them."
fi
