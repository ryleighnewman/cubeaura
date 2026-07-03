#!/bin/bash
# Builds Aura and assembles a launchable macOS .app bundle.
# Usage: ./build_app.sh [debug|release]   (default: release)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
# The bundle is named CubeAura.app: Finder and the Dock label show the bundle
# FILENAME, not CFBundleDisplayName, so the file itself must carry the new name.
APP="$ROOT/CubeAura.app"
CONFIG="${1:-release}"

echo ">> swift build ($CONFIG)"
swift build --package-path "$ROOT" -c "$CONFIG"
BIN="$ROOT/.build/$CONFIG/Aura"

echo ">> assembling bundle: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CubeAura"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Compile the layered Icon Composer icon (Resources/AppIcon.icon) so macOS 26
# renders the real Liquid Glass background behind the transparent cube. actool
# emits Assets.car (the layered icon) plus a legacy AppIcon.icns fallback for
# older systems; if the tool is unavailable, fall back to the flat icns.
ICONOUT="$(mktemp -d)"
if xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$ICONOUT" \
      --platform macosx --minimum-deployment-target 14.0 \
      --app-icon AppIcon --include-all-app-icons \
      --output-partial-info-plist "$ICONOUT/partial.plist" >/dev/null 2>&1 \
    && [ -f "$ICONOUT/Assets.car" ]; then
    cp "$ICONOUT/Assets.car" "$APP/Contents/Resources/Assets.car"
    cp "$ICONOUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
elif [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo ">> actool failed; using the flat AppIcon.icns"
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
rm -rf "$ICONOUT"
# The cube glyph, loaded at runtime for the menu bar and in-app brand mark.
if [ -f "$ROOT/Resources/CubeGlyph.png" ]; then
    cp "$ROOT/Resources/CubeGlyph.png" "$APP/Contents/Resources/CubeGlyph.png"
fi
# iCloud-synced Desktop adds Finder metadata that makes codesign fail with
# "resource fork ... detritus"; strip it first.
xattr -cr "$APP" 2>/dev/null || true
# Ad-hoc codesign (embedding entitlements) so the GUI app launches cleanly via
# `open`. For a notarized Developer ID build, see STORE.md.
codesign --force --deep --entitlements "$ROOT/Resources/Aura.entitlements" --sign - "$APP" >/dev/null 2>&1 \
    || codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo ">> done: $APP"
