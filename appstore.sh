#!/bin/bash
# Aura Mac App Store builder: a universal, sandboxed, signed .pkg ready to upload
# to App Store Connect.
#
# Local test (no credentials): ./appstore.sh
#   -> builds a universal, sandboxed, ad-hoc-signed .app for local launch.
#
# Real submission: set your distribution identities + profile, then ./appstore.sh
#   export APPLE_DISTRIBUTION="Apple Distribution: YOUR NAME (TEAMID)"
#   export INSTALLER_CERT="3rd Party Mac Developer Installer: YOUR NAME (TEAMID)"
#   export PROVISION_PROFILE="/path/to/Aura_MacAppStore.provisionprofile"
#   # optional, to validate/upload from here:
#   export APPLE_ID="you@example.com"; export TEAM_ID="TEAMID"; export APP_PASSWORD="app-specific-password"
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
# Assemble/sign the .app OUTSIDE iCloud. The Desktop is iCloud-synced, and iCloud
# stamps directories with com.apple.FinderInfo mid-build, which makes distribution
# codesign fail ("resource fork ... detritus") even right after `xattr -cr`. /tmp
# has no such sync, so the strip sticks. The signed .pkg still lands in $DIST.
APP="${TMPDIR:-/tmp}/CubeAura-appstore/CubeAura.app"
DIST="$ROOT/dist"
PB=/usr/libexec/PlistBuddy
VERSION="$($PB -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
ENT="$ROOT/Resources/Aura.appstore.entitlements"
PKG="$DIST/CubeAura-$VERSION.pkg"

# Build a universal binary as two single-arch builds + lipo. The combined
# `swift build --arch arm64 --arch x86_64` form routes through Xcode's SwiftBuild
# service, which deadlocks on "Discovering version info" in this toolchain; a
# single `--arch` uses the native build system and works, so do each slice on its
# own and stitch them together.
ARM_DIR="${TMPDIR:-/tmp}/cubeaura-arm64"
X86_DIR="${TMPDIR:-/tmp}/cubeaura-x86_64"
echo ">> building arm64 slice"
swift build --package-path "$ROOT" -c release --arch arm64 --scratch-path "$ARM_DIR"
echo ">> building x86_64 slice"
swift build --package-path "$ROOT" -c release --arch x86_64 --scratch-path "$X86_DIR"
ARM_BIN="$ARM_DIR/release/Aura"
X86_BIN="$X86_DIR/release/Aura"
BIN="${TMPDIR:-/tmp}/cubeaura-universal-Aura"
echo ">> lipo -> universal ($(lipo -archs "$ARM_BIN") + $(lipo -archs "$X86_BIN"))"
lipo -create "$ARM_BIN" "$X86_BIN" -output "$BIN"

echo ">> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CubeAura"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Layered Liquid Glass icon (see build_app.sh for the rationale).
ICONOUT="$(mktemp -d)"
if xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$ICONOUT" \
      --platform macosx --minimum-deployment-target 14.0 \
      --app-icon AppIcon --include-all-app-icons \
      --output-partial-info-plist "$ICONOUT/partial.plist" >/dev/null 2>&1 \
    && [ -f "$ICONOUT/Assets.car" ]; then
  cp "$ICONOUT/Assets.car" "$APP/Contents/Resources/Assets.car"
  cp "$ICONOUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
  echo ">> actool failed; using the flat AppIcon.icns"
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
rm -rf "$ICONOUT"
[ -f "$ROOT/Resources/CubeGlyph.png" ] && cp "$ROOT/Resources/CubeGlyph.png" "$APP/Contents/Resources/CubeGlyph.png"
printf 'APPL????' > "$APP/Contents/PkgInfo"
echo ">> binary archs: $(lipo -archs "$APP/Contents/MacOS/CubeAura" 2>/dev/null || echo unknown)"
mkdir -p "$DIST"

if [ -n "${APPLE_DISTRIBUTION:-}" ] && [ -n "${INSTALLER_CERT:-}" ] && [ -n "${PROVISION_PROFILE:-}" ]; then
  echo ">> embedding provisioning profile"
  cp "$PROVISION_PROFILE" "$APP/Contents/embedded.provisionprofile"

  xattr -cr "$APP" 2>/dev/null || true
  echo ">> signing app (Apple Distribution + App Sandbox entitlements)"
  codesign --force --timestamp --entitlements "$ENT" --sign "$APPLE_DISTRIBUTION" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"

  echo ">> building signed installer pkg"
  productbuild --component "$APP" /Applications --sign "$INSTALLER_CERT" "$PKG"
  echo ">> built: $PKG"

  if [ -n "${APPLE_ID:-}" ] && [ -n "${TEAM_ID:-}" ] && [ -n "${APP_PASSWORD:-}" ]; then
    echo ">> validating with App Store"
    xcrun altool --validate-app -f "$PKG" -t macos \
      --apple-id "$APPLE_ID" --team-id "$TEAM_ID" --password "$APP_PASSWORD" || true
    echo ">> to upload: xcrun altool --upload-app -f \"$PKG\" -t macos --apple-id \"$APPLE_ID\" --team-id \"$TEAM_ID\" --password \"$APP_PASSWORD\""
  else
    echo ">> next: drag $PKG into Transporter, or set APPLE_ID/TEAM_ID/APP_PASSWORD to validate + upload from here."
  fi
else
  echo ">> No distribution credentials set: ad-hoc signing the sandboxed app for local testing only."
  xattr -cr "$APP" 2>/dev/null || true
  codesign --force --entitlements "$ENT" --sign - "$APP" >/dev/null 2>&1 || true
  echo ">> Local sandboxed build at $APP (NOT distributable)."
  echo ">> Set APPLE_DISTRIBUTION, INSTALLER_CERT, and PROVISION_PROFILE to package for the App Store."
fi
