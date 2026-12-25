#!/usr/bin/env bash
set -euo pipefail

# SuperMonitor isolated local dev runner
# - Keeps ALL build artifacts inside ./.dev-build/ (zero ~/Library/Developer/Xcode/DerivedData clutter)
# - Places .metadata_never_index so macOS Spotlight NEVER indexes the dev .app bundle
# - Usage:
#     ./scripts/dev.sh               # Build and launch as independent .app via LaunchServices (proper macOS TCC identity!)
#     ./scripts/dev.sh --inherit-host # Launch child binary directly (inherits caller's TCC permissions)
#     ./scripts/dev.sh --watch       # Watch Sources/ and auto-rebuild + relaunch on save

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DEV_DIR="$ROOT_DIR/.dev-build"
BUILD_PATH="$DEV_DIR/swift-build"
MODULE_CACHE="$DEV_DIR/module-cache"
APP_BUNDLE="$DEV_DIR/SuperMonitor.app"
ENTITLEMENTS_PLIST="$DEV_DIR/entitlements.plist"
BUNDLE_ID="com.jiong.SuperMonitor.dev"
WATCH_MODE=false
INHERIT_HOST=false

for arg in "$@"; do
  case "$arg" in
    --watch) WATCH_MODE=true ;;
    --inherit-host) INHERIT_HOST=true ;;
  esac
done

mkdir -p "$DEV_DIR" "$MODULE_CACHE"
touch "$DEV_DIR/.metadata_never_index"

APP_PID=""

stop_running_app() {
  if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
    kill "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
  fi
  pkill -f "$APP_BUNDLE/Contents/MacOS/SuperMonitorApp" 2>/dev/null || true
}

cleanup() {
  echo ""
  echo "Stopping SuperMonitor dev instance..."
  stop_running_app
}
trap cleanup EXIT INT TERM

assemble_and_launch() {
  echo "[dev] Building SuperMonitor (isolated in .dev-build/)..."
  CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" swift build --package-path "$ROOT_DIR" --build-path "$BUILD_PATH" --product SuperMonitorApp

  local bin_path="$BUILD_PATH/debug/SuperMonitorApp"
  stop_running_app

  rm -rf "$APP_BUNDLE"
  mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
  cp "$bin_path" "$APP_BUNDLE/Contents/MacOS/SuperMonitorApp"

  cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>SuperMonitorApp</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SuperMonitor</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0-dev</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>SuperMonitor 需要控制「信息」App，用于在 AI 平台剩余额度过低或重置时通过 iMessage 发送提醒。</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>SuperMonitorGitHubRepo</key>
  <string>${GITHUB_REPO:-Jiongoh/SuperMonitor}</string>
</dict>
</plist>
PLIST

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

  # Sign with optional local certificate (SIGNING_IDENTITY="SuperMonitor Local Signer") or ad-hoc + AppleEvents entitlement.
  local sign_id="${SIGNING_IDENTITY:--}"
  codesign --force --entitlements "$ENTITLEMENTS_PLIST" --sign "$sign_id" "$APP_BUNDLE" >/dev/null 2>&1 \
    || codesign --force --sign "$sign_id" "$APP_BUNDLE" >/dev/null 2>&1 || true

  echo "[dev] Launching $APP_BUNDLE (Spotlight indexing disabled via .metadata_never_index)"
  if [[ "$INHERIT_HOST" == true ]]; then
    "$APP_BUNDLE/Contents/MacOS/SuperMonitorApp" &
    APP_PID=$!
  else
    # Launch via LaunchServices (`open -W`) so macOS recognizes SuperMonitor.app as its own Responsible Process
    # and properly displays native Automation ("控制信息") & Notification consent dialogs!
    open -W "$APP_BUNDLE" &
    APP_PID=$!
  fi
}

compute_sources_hash() {
  find "$ROOT_DIR/Sources" "$ROOT_DIR/Package.swift" -type f -name '*.swift' -print0 \
    | sort -z \
    | xargs -0 stat -f '%m %N' \
    | shasum -a 256 \
    | awk '{print $1}'
}

assemble_and_launch

if [[ "$WATCH_MODE" == true ]]; then
  echo "[dev] Watching Sources/ for changes (Ctrl+C to quit)..."
  LAST_HASH="$(compute_sources_hash)"
  while true; do
    sleep 1
    NEW_HASH="$(compute_sources_hash)"
    if [[ "$NEW_HASH" != "$LAST_HASH" ]]; then
      LAST_HASH="$NEW_HASH"
      echo ""
      echo "[dev] Change detected — rebuilding..."
      assemble_and_launch || echo "[dev] Build failed; waiting for next save..."
    fi
  done
else
  echo "[dev] Running (Ctrl+C to stop)..."
  wait "$APP_PID"
fi
