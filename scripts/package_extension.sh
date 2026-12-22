#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RELEASE_DIR="$PROJECT_ROOT/release"
VERSION="${VERSION:-1.0.0}"
ZIP_PATH="$RELEASE_DIR/tidemarks-chrome-store-${VERSION}.zip"
STAGING="$RELEASE_DIR/.ext_staging"

rm -rf "$STAGING" "$ZIP_PATH"
mkdir -p "$STAGING"
cp -R "$PROJECT_ROOT/Extension/"* "$STAGING/"

# Chrome Web Store rejects manifests containing a static "key" field; strip it cleanly.
python3 - "$STAGING/manifest.json" <<'EOF'
import json, sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as f:
    data = json.load(f)
data.pop("key", None)
with open(p, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
EOF

(cd "$STAGING" && zip -qr "$ZIP_PATH" .)
rm -rf "$STAGING"
echo "✓ Chrome Web Store package ready: $ZIP_PATH ($(du -sh "$ZIP_PATH" | awk '{print $1}'))"
