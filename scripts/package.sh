#!/bin/zsh
# Builds the release disk image:
#   dist/BrowserRouter-<version>.dmg          UDZO, HFS+, volume "Browser Router":
#                                             "Browser Router.app" (universal, ad-hoc signed)
#                                             and an "Applications" → /Applications symlink
#   dist/BrowserRouter-<version>.dmg.sha256   `shasum -a 256` format (check with `shasum -a 256 -c`)
# Refuses unless the working tree is clean and HEAD is tagged v<CFBundleShortVersionString>.
# With --snapshot it builds from any tree and names the files BrowserRouter-<version>-snapshot.dmg[.sha256].
# The DMG itself is not signed; only the app inside is (ad-hoc).
#
# Usage: ./scripts/package.sh [--snapshot]
set -euo pipefail
cd "${0:A:h}/.."

BUNDLE_ID=com.peakercope.BrowserRouter
APP="build/Browser Router.app"
STAGE=build/dmg-root
MOUNT=build/dmg-mount

SNAPSHOT=0
for arg in "$@"; do
  case $arg in
    --snapshot) SNAPSHOT=1 ;;
    *) print -u2 "Usage: ./scripts/package.sh [--snapshot]"; exit 2 ;;
  esac
done

fail() { print -u2 "package.sh: $1"; exit 1; }

VERSION=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
BUILD=$(plutil -extract CFBundleVersion raw Resources/Info.plist)

# 1. Release builds come only from a clean tree whose HEAD is tagged v<version> (GPL: the binary
#    matches the published source).
if (( SNAPSHOT )); then
  NAME="BrowserRouter-$VERSION-snapshot.dmg"
  COMMIT=$(git rev-parse HEAD 2>/dev/null || print "none (no git commit)")
else
  [[ -z "$(git status --porcelain 2>&1)" ]] && git rev-parse --verify -q HEAD >/dev/null 2>&1 \
    || fail "refusing: the working tree must be a clean git checkout (use --snapshot for a test build)"
  TAG=$(git describe --exact-match --tags HEAD 2>/dev/null) || TAG=""
  [[ $TAG == "v$VERSION" ]] || fail "refusing: HEAD must be tagged v$VERSION (found: ${TAG:-no tag}); use --snapshot for a test build"
  NAME="BrowserRouter-$VERSION.dmg"
  COMMIT=$(git rev-parse HEAD)
fi

# 2. Universal build.
./scripts/build.sh release --universal

# 3. Verify the app bundle.
BINARY="$APP/Contents/MacOS/BrowserRouter"
[[ "$(lipo -archs "$BINARY")" == "x86_64 arm64" ]] || fail "architectures are '$(lipo -archs "$BINARY")', expected 'x86_64 arm64'"
for ARCH in x86_64 arm64; do
  MINOS=$(vtool -arch "$ARCH" -show-build "$BINARY" | awk '/minos/ {print $2}')
  [[ $MINOS == "14.0" ]] || fail "$ARCH slice has minos '$MINOS', expected 14.0"
done
codesign --verify --deep --strict "$APP" || fail "codesign --verify failed for $APP"
[[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == "$BUNDLE_ID" ]] || fail "bundle ID is not $BUNDLE_ID"
[[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" == "$VERSION" ]] || fail "version mismatch"
[[ "$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")" == "$BUILD" ]] || fail "build number mismatch"
[[ -f "$APP/Contents/Resources/AppIcon.icns" ]] || fail "AppIcon.icns missing"
EXPECTED_BUNDLE="Contents
Contents/Info.plist
Contents/MacOS
Contents/MacOS/BrowserRouter
Contents/Resources
Contents/Resources/AppIcon.icns
Contents/_CodeSignature
Contents/_CodeSignature/CodeResources"
ACTUAL_BUNDLE=$(cd "$APP" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort)
[[ $ACTUAL_BUNDLE == "$EXPECTED_BUNDLE" ]] || fail "unexpected bundle contents:
$ACTUAL_BUNDLE"
CDHASH=$(codesign -dvvv "$APP" 2>&1 | awk -F= '/^CDHash=/ {print $2}')

# 4. Stage: the app (ditto keeps the signature and attributes) and the Applications link.
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Browser Router.app"
ln -s /Applications "$STAGE/Applications"

# 5. Create the image.
mkdir -p dist
DMG="dist/$NAME"
rm -f "$DMG" "$DMG.sha256"
hdiutil create -volname "Browser Router" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

# 6. Verify the image. The trap detaches it if any check fails.
detach() { [[ -d $MOUNT ]] && { hdiutil detach "$MOUNT" -quiet 2>/dev/null || hdiutil detach "$MOUNT" -force -quiet 2>/dev/null; rmdir "$MOUNT" 2>/dev/null; }; return 0; }
trap detach EXIT INT TERM
hdiutil verify "$DMG" || fail "hdiutil verify failed"
[[ "$(hdiutil imageinfo "$DMG" | awk '/^Format:/ {print $2}')" == "UDZO" ]] || fail "image format is not UDZO"
rm -rf "$MOUNT"
mkdir -p "$MOUNT"
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$DMG" >/dev/null
TOP=$(ls -A "$MOUNT" | grep -vx '.fseventsd' | LC_ALL=C sort)
[[ $TOP == "Applications
Browser Router.app" ]] || fail "unexpected volume contents:
$TOP"
[[ -L "$MOUNT/Applications" && "$(readlink "$MOUNT/Applications")" == "/Applications" ]] || fail "Applications is not a symlink to /Applications"
codesign --verify --deep --strict "$MOUNT/Browser Router.app" || fail "the app on the volume fails codesign --verify"
MOUNTED_CDHASH=$(codesign -dvvv "$MOUNT/Browser Router.app" 2>&1 | awk -F= '/^CDHash=/ {print $2}')
[[ $MOUNTED_CDHASH == "$CDHASH" ]] || fail "cdhash on the volume ($MOUNTED_CDHASH) differs from build/ ($CDHASH)"
detach
trap - EXIT INT TERM

# 7. Checksum.
(cd dist && shasum -a 256 "$NAME" > "$NAME.sha256")

# 8. Release-note facts.
print "Package:       $DMG"
print "Version:       $VERSION ($BUILD)"
print "Commit:        $COMMIT"
print "SHA-256:       $(cut -d' ' -f1 "$DMG.sha256")"
print "Architectures: $(lipo -archs "$BINARY")"
