#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RELEASE_DIR="$PROJECT_ROOT/release"
APP_NAME="Tidemarks"
VERSION="${VERSION:-1.0.0}"
HOST_ARCH="$(uname -m)"
ARCH="${ARCH:-$HOST_ARCH}"
APP_BUNDLE="$RELEASE_DIR/${APP_NAME}.app"

cd "$PROJECT_ROOT"

if [[ "$ARCH" == "$HOST_ARCH" ]]; then
    echo "── Running test suite..."
    swift test
fi

echo "── Building release binaries (${ARCH})..."
swift build -c release --arch "$ARCH" -Xswiftc -file-prefix-map -Xswiftc "${PROJECT_ROOT}=."

BIN_DIR="$(swift build -c release --arch "$ARCH" --show-bin-path)"
echo "── Assembling ${APP_NAME}.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_DIR/Tidemarks" "$APP_BUNDLE/Contents/MacOS/Tidemarks"
cp "$BIN_DIR/tidemarks-bridge" "$APP_BUNDLE/Contents/MacOS/tidemarks-bridge"
strip -x "$APP_BUNDLE/Contents/MacOS/Tidemarks" "$APP_BUNDLE/Contents/MacOS/tidemarks-bridge"
chmod +x "$APP_BUNDLE/Contents/MacOS/Tidemarks" "$APP_BUNDLE/Contents/MacOS/tidemarks-bridge"

# Icon & browser extension bundle
cp "$PROJECT_ROOT/assets/icon/tidemarks.icns" "$APP_BUNDLE/Contents/Resources/Tidemarks.icns"
cp -R "$PROJECT_ROOT/Extension" "$APP_BUNDLE/Contents/Resources/Extension"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>app.tidemarks.macos</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleExecutable</key>
    <string>Tidemarks</string>
    <key>CFBundleIconFile</key>
    <string>Tidemarks</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
</dict>
</plist>
EOF

# Persistent certificate signing when CODESIGN_IDENTITY is provided (works for
# both self-signed persistent .p12 certs and Apple Developer ID certs); falls back to ad-hoc.
SIGN_ID="${CODESIGN_IDENTITY:--}"
if [[ "$SIGN_ID" == "-" ]]; then
    echo "── Applying ad-hoc signature..."
    codesign --force --deep --sign - "$APP_BUNDLE"
else
    echo "── Signing with persistent identity: $SIGN_ID..."
    codesign --force --options runtime --sign "$SIGN_ID" "$APP_BUNDLE/Contents/MacOS/tidemarks-bridge"
    codesign --force --options runtime --sign "$SIGN_ID" "$APP_BUNDLE"
fi

echo "✓ Built: $APP_BUNDLE"
echo "  Architecture: $(file "$APP_BUNDLE/Contents/MacOS/Tidemarks")"
