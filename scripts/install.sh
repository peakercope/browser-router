#!/bin/zsh
# Builds and installs Browser Router for manual testing:
#   ~/Applications/Browser Router.app, registered with LaunchServices.
# Quits a running copy first so the new binary is the one that receives URLs.
# This script never writes to /Applications and never changes the default browser.
# Usage: ./scripts/install.sh [debug|release] [--universal]   (arguments are passed to build.sh)
set -euo pipefail
cd "${0:A:h}/.."

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
DEST_DIR="$HOME/Applications"
DEST="$DEST_DIR/Browser Router.app"
BUNDLE_ID=com.peakercope.BrowserRouter

./scripts/build.sh "$@"

# Quit a running instance (ignore if not running).
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
for _ in {1..20}; do pgrep -x BrowserRouter >/dev/null || break; sleep 0.25; done
pkill -x BrowserRouter 2>/dev/null || true

mkdir -p "$DEST_DIR"
rm -rf "$DEST"
cp -R "build/Browser Router.app" "$DEST"

# Only the installed copy should be known to LaunchServices under our bundle ID.
"$LSREGISTER" -u "$(pwd)/build/Browser Router.app" >/dev/null 2>&1 || true
"$LSREGISTER" -f -R "$DEST"

echo "Installed: $DEST"
echo "Launch with: open \"$DEST\""
