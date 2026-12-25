#!/usr/bin/env bash
set -euo pipefail

# Build Release SuperMonitor.app and package distributable .dmg (first install) + .zip (in-app auto-update) + .sha256.
# Usage:
#   ./scripts/build-dmg.sh                                           # Ad-hoc signed (for CI / quick build)
#   VERSION=0.2.0 SIGNING_IDENTITY="SuperMonitor Local" ./scripts/build-dmg.sh

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-0.1.0}"
VERSION="${VERSION#v}"
ARCH="${ARCH:-$(uname -m)}"
BUNDLE_ID="${BUNDLE_ID:-com.jiong.SuperMonitor}"
GITHUB_REPO="${GITHUB_REPO:-Jiongoh/SuperMonitor}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

DIST_DIR="$ROOT_DIR/dist"
BUILD_PATH="$ROOT_DIR/.dev-build/swift-release"
MODULE_CACHE="$ROOT_DIR/.dev-build/module-cache"
STAGING_DIR="$DIST_DIR/staging"
APP_BUNDLE="$STAGING_DIR/SuperMonitor.app"
DMG_NAME="SuperMonitor-${VERSION}-${ARCH}.dmg"
ZIP_NAME="SuperMonitor-${VERSION}-${ARCH}.zip"
DMG_PATH="$DIST_DIR/${DMG_NAME}"
ZIP_PATH="$DIST_DIR/${ZIP_NAME}"

mkdir -p "$ROOT_DIR/.dev-build" "$MODULE_CACHE" "$DIST_DIR"
touch "$ROOT_DIR/.dev-build/.metadata_never_index"

echo "[build] Compiling Release binary (v${VERSION}, ${ARCH})..."
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" swift build -c release --package-path "$ROOT_DIR" --build-path "$BUILD_PATH" --product SuperMonitorApp

BIN_PATH="$BUILD_PATH/release/SuperMonitorApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "[build] Assembling SuperMonitor.app..."
rm -rf "$STAGING_DIR" "$DMG_PATH" "${DMG_PATH}.sha256" "$ZIP_PATH" "${ZIP_PATH}.sha256"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/SuperMonitorApp"

echo "[icon] Generating AppIcon.icns..."
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" swift "$ROOT_DIR/scripts/generate-icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>SuperMonitorApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SuperMonitor</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>SuperMonitor 需要控制「信息」App，用于在 AI 平台剩余额度过低或重置时通过 iMessage 发送提醒。</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>SuperMonitorGitHubRepo</key>
  <string>${GITHUB_REPO}</string>
</dict>
</plist>
PLIST

ENTITLEMENTS_PLIST="$ROOT_DIR/.dev-build/entitlements.plist"
cat > "$ENTITLEMENTS_PLIST" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.automation.apple-events</key>
  <true/>
</dict>
</plist>
ENT

echo "[sign] Signing with identity: ${SIGNING_IDENTITY}"
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
  codesign --force --deep --entitlements "$ENTITLEMENTS_PLIST" --sign "-" "$APP_BUNDLE"
else
  codesign --force --deep --options runtime --entitlements "$ENTITLEMENTS_PLIST" --sign "$SIGNING_IDENTITY" "$APP_BUNDLE" 2>/dev/null \
    || codesign --force --deep --entitlements "$ENTITLEMENTS_PLIST" --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
fi

echo "[zip] Creating auto-update archive $ZIP_PATH..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

ln -s /Applications "$STAGING_DIR/Applications"

echo "[dmg] Creating installer image $DMG_PATH..."
hdiutil create \
  -volname "SuperMonitor ${VERSION}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

# Use relative basenames inside .sha256 files so verification works cleanly on any machine and leaks zero local paths.
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256"
  shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256"
)

rm -rf "$STAGING_DIR"

echo ""
echo "✅ Build complete (v${VERSION}):"
echo "   DMG:        $DMG_PATH"
echo "   DMG SHA256: $(cat "${DMG_PATH}.sha256")"
echo "   ZIP:        $ZIP_PATH"
echo "   ZIP SHA256: $(cat "${ZIP_PATH}.sha256")"
