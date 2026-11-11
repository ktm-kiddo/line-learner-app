#!/bin/zsh
# Builds "Greenroom.app" and wraps it in a drag-to-Applications disk image.
# Output: build/Greenroom-<version>.dmg
#
# Uses only the built-in hdiutil. (No Finder window styling: that needs AppleScript driving
# Finder on screen.) The app is ad-hoc signed, not notarised, so on another Mac the first launch
# is blocked once: then System Settings → Privacy & Security → "Open Anyway". (Right-click → Open
# no longer bypasses this on macOS 15 and later.)
set -e
cd "$(dirname "$0")/.."
./scripts/bundle.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "build/Greenroom.app/Contents/Info.plist")
STAGE=build/dmg-stage
DMG="build/Greenroom-$VERSION.dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "build/Greenroom.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -quiet -volname "Greenroom" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
rm -rf "$STAGE"
hdiutil verify -quiet "$DMG"
echo "Built $DMG ($(du -h "$DMG" | cut -f1 | xargs))"
