#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RELEASE_DIR="$PROJECT_ROOT/release"
VERSION="${VERSION:-1.1.0}"
ZIP_PATH="$RELEASE_DIR/tidemarks-firefox-amo-${VERSION}.zip"
STAGING="$RELEASE_DIR/.ff_ext_staging"

rm -rf "$STAGING" "$ZIP_PATH"
mkdir -p "$STAGING"
cp -R "$PROJECT_ROOT/ExtensionFirefox/"* "$STAGING/"
cp -R "$PROJECT_ROOT/Extension/icons" "$STAGING/icons"
cp -R "$PROJECT_ROOT/Extension/_locales" "$STAGING/_locales"
cp "$PROJECT_ROOT/Extension/popup.html" "$STAGING/popup.html"
cp "$PROJECT_ROOT/Extension/popup.js" "$STAGING/popup.js"
cp "$PROJECT_ROOT/Extension/sync_e2ee.js" "$STAGING/sync_e2ee.js"

(cd "$STAGING" && zip -qr "$ZIP_PATH" .)
rm -rf "$STAGING"
echo "✓ Firefox Add-ons (AMO) package ready: $ZIP_PATH ($(du -sh "$ZIP_PATH" | awk '{print $1}'))"
