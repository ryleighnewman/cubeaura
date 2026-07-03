#!/bin/bash
# Aura release builder: produces a signed, notarized, stapled .app and .dmg for
# Developer ID distribution (the store-grade path for a serial-hardware app).
#
# Local test (no credentials): ./release.sh
#   -> builds a release .app + .dmg, ad-hoc signed (for local launch only).
#
# Real release: set your credentials, then ./release.sh
#   export DEVELOPER_ID_APP="Developer ID Application: YOUR NAME (TEAMID)"
#   export NOTARY_PROFILE="aura-notary"     # a stored notarytool profile, OR:
#   export APPLE_ID="you@example.com"; export TEAM_ID="TEAMID"; export APP_PASSWORD="app-specific-password"
#
# Create the notarytool profile once with:
#   xcrun notarytool store-credentials aura-notary --apple-id you@example.com --team-id TEAMID --password app-specific-password
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/Aura.app"
DIST="$ROOT/dist"
NAME="Aura"
PB=/usr/libexec/PlistBuddy
VERSION="$($PB -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
BUILD="$($PB -c 'Print CFBundleVersion' "$ROOT/Resources/Info.plist")"

echo ">> Aura $VERSION ($BUILD)"
echo ">> swift build (release)"
swift build --package-path "$ROOT" -c release
BIN="$ROOT/.build/release/Aura"

echo ">> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Aura"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

mkdir -p "$DIST"
DMG="$DIST/$NAME-$VERSION.dmg"
ENT="$ROOT/Resources/Aura.entitlements"

make_dmg() {
  echo ">> building DMG: $DMG"
  rm -f "$DMG"
  local stage; stage="$(mktemp -d)"
  cp -R "$APP" "$stage/"
  ln -s /Applications "$stage/Applications"
  hdiutil create -volname "$NAME $VERSION" -srcfolder "$stage" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$stage"
}

if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  echo ">> signing app (Developer ID, hardened runtime)"
  codesign --force --options runtime --timestamp --entitlements "$ENT" \
    --sign "$DEVELOPER_ID_APP" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"

  ZIP="$DIST/$NAME-$VERSION.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"

  echo ">> notarizing app"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  else
    xcrun notarytool submit "$ZIP" --apple-id "$APPLE_ID" --team-id "$TEAM_ID" --password "$APP_PASSWORD" --wait
  fi
  xcrun stapler staple "$APP"

  make_dmg
  echo ">> signing + notarizing DMG"
  codesign --force --timestamp --sign "$DEVELOPER_ID_APP" "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  else
    xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --team-id "$TEAM_ID" --password "$APP_PASSWORD" --wait
  fi
  xcrun stapler staple "$DMG"

  echo ">> Gatekeeper check:"
  spctl -a -vvv --type execute "$APP" || true
  echo ">> RELEASE READY: $DMG (signed, notarized, stapled)"
else
  echo ">> No DEVELOPER_ID_APP set: ad-hoc signing (local launch only, NOT distributable)"
  codesign --force --deep --entitlements "$ENT" --sign - "$APP" >/dev/null 2>&1 || true
  make_dmg
  echo ">> Local build done: $APP and $DMG (ad-hoc; re-run with credentials to notarize)"
fi
