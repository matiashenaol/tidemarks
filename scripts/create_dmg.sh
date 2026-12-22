#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RELEASE_DIR="$PROJECT_ROOT/release"
APP_NAME="Tidemarks"
VERSION="${VERSION:-1.0.0}"
ARCH="${ARCH:-$(uname -m)}"
APP_BUNDLE="$RELEASE_DIR/${APP_NAME}.app"
DMG_PATH="$RELEASE_DIR/${APP_NAME}-${VERSION}-${ARCH}.dmg"
STAGING="$RELEASE_DIR/.dmg_staging"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "Error: $APP_BUNDLE not found. Run ./scripts/build.sh first." >&2
    exit 1
fi

rm -rf "$STAGING" "$DMG_PATH"
mkdir -p "$STAGING"
cp -R "$APP_BUNDLE" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

echo "── Creating compressed DMG..."
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

rm -rf "$STAGING"
echo "✓ DMG ready: $DMG_PATH ($(du -sh "$DMG_PATH" | awk '{print $1}'))"
echo "  Note: Signed ad-hoc only (not Developer ID signed or notarized)."
