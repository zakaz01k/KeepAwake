#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="${1:-release}"
SIGN_IDENTITY="${KEEPAWAKE_SIGN_IDENTITY:--}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/KeepAwake.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Generating AppIcon.icns..."
if [[ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  swift "$ROOT_DIR/Scripts/generate-icon.swift"
fi

echo "==> Building Swift targets ($CONFIG)..."
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

for bin in KeepAwakeApp keepawake-cli KeepAwakeWatchdog; do
  if [[ ! -x "$BIN_DIR/$bin" ]]; then
    echo "error: expected built executable at $BIN_DIR/$bin" >&2
    exit 1
  fi
done

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/KeepAwakeApp" "$MACOS_DIR/KeepAwakeApp"
cp "$BIN_DIR/keepawake-cli" "$HELPERS_DIR/keepawake-cli"
cp "$BIN_DIR/KeepAwakeWatchdog" "$HELPERS_DIR/KeepAwakeWatchdog"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

chmod 0755 "$MACOS_DIR/KeepAwakeApp" "$HELPERS_DIR/keepawake-cli" "$HELPERS_DIR/KeepAwakeWatchdog"
chmod 0644 "$CONTENTS_DIR/Info.plist" "$RESOURCES_DIR/AppIcon.icns"

echo "==> Signing nested helpers and bundle (identity: $SIGN_IDENTITY)..."
codesign --force --sign "$SIGN_IDENTITY" --identifier "com.keepawake.watchdog" "$HELPERS_DIR/KeepAwakeWatchdog"
codesign --force --sign "$SIGN_IDENTITY" --identifier "com.keepawake.cli" "$HELPERS_DIR/keepawake-cli"
codesign --force --sign "$SIGN_IDENTITY" --identifier "com.keepawake.app" "$APP_BUNDLE"

echo "==> Verifying bundle signature..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Done: $APP_BUNDLE"
