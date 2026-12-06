#!/bin/zsh
# Builds "Greenroom.app": release binary + Info.plist (microphone & speech permissions,
# document types) + icon, ad-hoc signed. Output: build/Greenroom.app
set -e
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
./scripts/build.sh -c "$CONFIG"
BIN="$(./scripts/build.sh -c "$CONFIG" --show-bin-path)/LineLearner"

APP="build/Greenroom.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LineLearner"

if [[ ! -f build/AppIcon.icns ]]; then
  swift scripts/assets/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# CFBundleShortVersionString is the version people see; CFBundleVersion must be numeric (it's
# compared by macOS), so it's the commit count when this is a git checkout.
VERSION="0.1.0"
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo "1")
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Greenroom</string>
  <key>CFBundleDisplayName</key><string>Greenroom</string>
  <key>CFBundleIdentifier</key><string>org.linelearner.LineLearner</string>
  <key>CFBundleExecutable</key><string>LineLearner</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Greenroom listens while you say your lines so it knows when you've finished and how accurately you said them.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Your speech is transcribed on this Mac to follow along with your lines and give you feedback.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Greenroom Script</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>org.greenroom.file</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Greenroom Script</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>org.linelearner.script</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Greenroom Script with Audio</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>org.linelearner.package</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Script</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>CFBundleTypeExtensions</key><array><string>fountain</string><string>fdx</string><string>pdf</string><string>docx</string><string>doc</string><string>rtf</string><string>odt</string><string>txt</string><string>md</string></array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>org.greenroom.file</string>
      <key>UTTypeDescription</key><string>Greenroom Script</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>greenroom</string></array></dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>org.linelearner.script</string>
      <key>UTTypeDescription</key><string>Greenroom Script</string>
      <key>UTTypeConformsTo</key><array><string>public.json</string></array>
      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>linelearner</string></array></dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>org.linelearner.package</string>
      <key>UTTypeDescription</key><string>Greenroom Script with Audio</string>
      <key>UTTypeConformsTo</key><array><string>public.zip-archive</string></array>
      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>linelearnerpack</string></array></dict>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "Built $APP"
