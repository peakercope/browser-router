#!/bin/zsh
# Builds "Browser Router.app" (ad-hoc signed) and the end-to-end test fixtures without Xcode
# (Command Line Tools + SwiftPM only).
#   build/Browser Router.app      the app (fixtures are never copied into it)
#   build/fixtures/               test-only senders and recorder browsers (registered by e2e-matrix.sh)
# Usage: ./scripts/build.sh [debug|release] [--universal]   (default: release, host architecture)
#   --universal  the app binary is built for arm64 and x86_64 separately and merged with lipo.
#                The fixtures stay host-arch.
set -euo pipefail
cd "${0:A:h}/.."
ROOT=$(pwd)

CONFIG=release
UNIVERSAL=0
for arg in "$@"; do
  case $arg in
    --universal) UNIVERSAL=1 ;;
    debug|release) CONFIG=$arg ;;
    *) print -u2 "Usage: ./scripts/build.sh [debug|release] [--universal]"; exit 2 ;;
  esac
done
OUT=build
APP="$OUT/Browser Router.app"
FIX="$OUT/fixtures"

swift build -c "$CONFIG" --product BrowserRouter
swift build -c "$CONFIG" --product SenderFixture
swift build -c "$CONFIG" --product RecorderBrowser
BIN=$(swift build -c "$CONFIG" --show-bin-path)

# 1. The app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if (( UNIVERSAL )); then
  SLICES=()
  for ARCH in arm64 x86_64; do
    FLAGS=(-c "$CONFIG" --triple "$ARCH-apple-macosx14.0" --scratch-path ".build/$ARCH")
    swift build "${FLAGS[@]}" --product BrowserRouter
    SLICES+=("$(swift build "${FLAGS[@]}" --show-bin-path)/BrowserRouter")
  done
  lipo -create -output "$APP/Contents/MacOS/BrowserRouter" "${SLICES[@]}"
else
  cp "$BIN/BrowserRouter" "$APP/Contents/MacOS/BrowserRouter"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

# 2. Fixtures
rm -rf "$FIX"
mkdir -p "$FIX" "$OUT/e2e"

fixture_plist() { # <path> <bundle id> <executable> <name> [extra plist xml]
  cat > "$1" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>$3</string>
<key>CFBundleName</key><string>$4</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
${5:-}
</dict></plist>
EOF
}

# 2a. Bare CLI sender (not inside any .app)
cp "$BIN/SenderFixture" "$FIX/sender-cli"
codesign --force --sign - "$FIX/sender-cli"

# 2b. Top-level app sender
S="$FIX/SenderFixture.app"
mkdir -p "$S/Contents/MacOS"
cp "$BIN/SenderFixture" "$S/Contents/MacOS/SenderFixture"
fixture_plist "$S/Contents/Info.plist" com.peakercope.e2e.Sender SenderFixture "Sender Fixture"
codesign --force --sign - "$S"

# 2c. Helper nested inside an outer app (mimics Electron's "Slack Helper.app")
O="$FIX/OuterFixture.app"
H="$O/Contents/Frameworks/Outer Helper.app"
mkdir -p "$O/Contents/MacOS" "$H/Contents/MacOS"
cp "$BIN/SenderFixture" "$O/Contents/MacOS/OuterFixture"
cp "$BIN/SenderFixture" "$H/Contents/MacOS/Outer Helper"
fixture_plist "$O/Contents/Info.plist" com.peakercope.e2e.Outer OuterFixture "Outer Fixture"
fixture_plist "$H/Contents/Info.plist" com.peakercope.e2e.Outer.helper "Outer Helper" "Outer Helper"
codesign --force --sign - "$H"
codesign --force --sign - "$O"

# 2d. Two recorder "browsers". LSHandlerRank None: they can open http(s) and HTML when asked
#     explicitly, but are never chosen as a default handler.
for ID in A B; do
  R="$FIX/Recorder$ID.app"
  mkdir -p "$R/Contents/MacOS"
  cp "$BIN/RecorderBrowser" "$R/Contents/MacOS/RecorderBrowser"
  fixture_plist "$R/Contents/Info.plist" "com.peakercope.e2e.Recorder$ID" RecorderBrowser "Recorder $ID" "
<key>RecorderLogPath</key><string>$ROOT/$OUT/e2e/recorder-$ID.log</string>
<key>CFBundleURLTypes</key><array><dict>
  <key>CFBundleURLName</key><string>Recorder $ID</string>
  <key>CFBundleTypeRole</key><string>Viewer</string>
  <key>LSHandlerRank</key><string>None</string>
  <key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
  <key>CFBundleTypeName</key><string>HTML document</string>
  <key>CFBundleTypeRole</key><string>Viewer</string>
  <key>LSHandlerRank</key><string>None</string>
  <key>LSItemContentTypes</key><array><string>public.html</string><string>public.xhtml</string></array>
</dict></array>"
  codesign --force --sign - "$R"
done

echo "Built: $ROOT/$APP"
echo "Fixtures: $ROOT/$FIX"
