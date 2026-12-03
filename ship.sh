#!/bin/bash
set -e

APP_NAME="SubLite"
APP_BUNDLE="${APP_NAME}.app"
DMG_NAME="${APP_NAME}.dmg"
ZIP_NAME="${APP_NAME}.zip"
STAGE_DIR="dmg_stage"

echo "Building ${APP_BUNDLE}..."
./build.sh

echo "Creating ${ZIP_NAME}..."
rm -f "$ZIP_NAME"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_NAME"

echo "Creating ${DMG_NAME}..."
rm -rf "$STAGE_DIR" "$DMG_NAME"
mkdir -p "$STAGE_DIR"
cp -R "$APP_BUNDLE" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_NAME"
rm -rf "$STAGE_DIR"

echo "Done! Shareable files created:"
ls -lh "$ZIP_NAME" "$DMG_NAME"
