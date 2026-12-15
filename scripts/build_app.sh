#!/bin/bash
# Builds FocusGate.app (universal: Apple Silicon + Intel), a .zip and a .dmg.
# Usage: scripts/build_app.sh [version] [build-number]
set -euo pipefail

VERSION="${1:-0.0.0-dev}"
BUILD="${2:-1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="$ROOT/build"
APP="$OUT/FocusGate.app"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Compiling (release, universal)"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
cp "$BIN_DIR/FocusGate" "$APP/Contents/MacOS/FocusGate"

echo "==> Info.plist (version $VERSION, build $BUILD)"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Icon"
swift scripts/make_icon.swift "$OUT/AppIcon.iconset"
iconutil -c icns "$OUT/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Codesign (ad-hoc)"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"

echo "==> Packaging"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/FocusGate-$VERSION.zip"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Programme"
hdiutil create -volname "FocusGate $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$OUT/FocusGate-$VERSION.dmg"
rm -rf "$STAGE" "$OUT/AppIcon.iconset"

lipo -info "$APP/Contents/MacOS/FocusGate"
echo "==> Done: $OUT"
ls -la "$OUT"
