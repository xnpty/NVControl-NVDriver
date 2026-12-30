#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/NVControl.app"

if [ ! -d "$APP" ]; then
  echo "NVControl.app not found at $APP; running build_app.sh first..."
  bash "$ROOT/scripts/build_app.sh"
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG_NAME="NVControl-${VERSION}-NVDriver.dmg"
DMG_PATH="$DIST/$DMG_NAME"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/nvcontrol-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

echo "[1/3] Staging NVControl.app v${VERSION} and /Applications link..."
ditto "$APP" "$STAGE/NVControl.app"
ln -s /Applications "$STAGE/Applications"

if [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
  cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a V "$STAGE/.VolumeIcon.icns" || true
  fi
fi

echo "[2/3] Creating compressed UDZO disk image -> $DMG_PATH..."
rm -f "$DMG_PATH"
hdiutil create \
  -volname "NVControl ${VERSION}" \
  -srcfolder "$STAGE" \
  -fs HFS+ \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

echo "[3/3] Verifying DMG integrity & code signature inside image..."
hdiutil verify "$DMG_PATH"

MOUNT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nvcontrol-mnt.XXXXXX")"
hdiutil attach "$DMG_PATH" -readonly -nobrowse -mountpoint "$MOUNT_DIR" >/dev/null
cleanup_mount() {
  hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DIR" -force -quiet 2>/dev/null || true
  rmdir "$MOUNT_DIR" 2>/dev/null || true
}
trap 'cleanup_mount; rm -rf "$STAGE"' EXIT

codesign --verify --deep --strict "$MOUNT_DIR/NVControl.app"
test -L "$MOUNT_DIR/Applications"
cleanup_mount
trap 'rm -rf "$STAGE"' EXIT

SHASUM="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"
echo "DONE: $DMG_PATH ($SIZE)"
echo "SHA256: $SHASUM"
