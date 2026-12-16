#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/dist/KeepAwake.app"
APP_DST="/Applications/KeepAwake.app"
HELPER_DIR="/Library/PrivilegedHelperTools"
HELPER_DST="$HELPER_DIR/com.keepawake.watchdog"
CLI_LINK="/usr/local/bin/keepawake-cli"

if [[ ! -d "$APP_SRC" ]]; then
  echo "error: $APP_SRC does not exist. Run 'bash Scripts/build-app.sh' first." >&2
  exit 1
fi

if [[ "$EUID" -ne 0 ]]; then
  echo "error: run this installer with sudo (e.g. 'sudo bash Scripts/install-app.sh')." >&2
  exit 1
fi

echo "==> Installing $APP_DST..."
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
chown -R root:wheel "$APP_DST"
chmod -R go-w "$APP_DST"

echo "==> Installing trusted watchdog helper at $HELPER_DST..."
install -d -o root -g wheel -m 0755 "$HELPER_DIR"
install -o root -g wheel -m 0755 "$APP_DST/Contents/Helpers/KeepAwakeWatchdog" "$HELPER_DST"

echo "==> Linking keepawake-cli at $CLI_LINK..."
install -d -o root -g wheel -m 0755 /usr/local/bin
ln -sfn "$APP_DST/Contents/Helpers/keepawake-cli" "$CLI_LINK"

echo "==> Verifying installed signatures..."
codesign --verify --deep --strict --verbose=2 "$APP_DST"
codesign --verify --strict --verbose=2 "$HELPER_DST"

echo "==> Installed KeepAwake successfully!"
echo "    App:      $APP_DST"
echo "    Watchdog: $HELPER_DST"
echo "    CLI:      $CLI_LINK"
