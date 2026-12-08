#!/bin/zsh
# Builds "Greenroom.app": release binary + Info.plist (microphone & speech permissions,
# document types) + icon + privacy manifest, ad-hoc signed. Output: build/Greenroom.app
#
# LL_APP_STORE=1 ./scripts/bundle.sh builds the Mac App Store variant instead, beside the
# everyday copy rather than over it: build/AppStore/Greenroom.app, without private API and signed
# with the App Sandbox entitlements (scripts/assets/AppStore.entitlements). It's signed ad hoc,
# which runs on this Mac for trying the sandbox. For upload (a paid Apple Developer account), set
#   LL_SIGN_IDENTITY          the app certificate's name ("Apple Distribution: …")
#   LL_PROVISIONING_PROFILE   the Mac App Store profile for org.linelearner.LineLearner (a file)
#   LL_INSTALLER_IDENTITY     the installer certificate's name ("3rd Party Mac Developer Installer: …")
# and it also writes build/AppStore/Greenroom-<version>-<build>.pkg, to send with Transporter.
# Sandboxed, it keeps its library, voices and
# settings in a container of its own under ~/Library/Containers (shown as "Greenroom" in
# Finder), so it starts empty and leaves the everyday copy's data alone.
set -e
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
if [[ "$LL_APP_STORE" == "1" ]]; then export LL_APP_STORE; OUT="build/AppStore"; else unset LL_APP_STORE; OUT="build"; fi
./scripts/build.sh -c "$CONFIG"
BIN="$(./scripts/build.sh -c "$CONFIG" --show-bin-path)/LineLearner"

APP="$OUT/Greenroom.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LineLearner"

if [[ ! -f build/AppIcon.icns ]]; then
  swift scripts/assets/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp scripts/assets/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"

# CFBundleShortVersionString is the version people see; CFBundleVersion must be numeric (it's
# compared by macOS), so it's the commit count when this is a git checkout.
VERSION="0.1.0"
BUNDLE_ID="org.linelearner.LineLearner"
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo "1")
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Greenroom</string>
  <key>CFBundleDisplayName</key><string>Greenroom</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>LineLearner</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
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

if [[ "$LL_APP_STORE" == "1" ]]; then
  IDENTITY=${LL_SIGN_IDENTITY:--}
  ENTITLEMENTS=scripts/assets/AppStore.entitlements
  # For upload: the provisioning profile goes inside the app, and the app's identifier and team
  # (which TestFlight and the store look for in the signature) are taken from it.
  if [[ -n "$LL_PROVISIONING_PROFILE" ]]; then
    cp "$LL_PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
    PROFILE="$OUT/profile.plist"
    security cms -D -i "$LL_PROVISIONING_PROFILE" > "$PROFILE" 2>/dev/null
    read_profile() { /usr/libexec/PlistBuddy -c "Print :Entitlements:$1" "$PROFILE" 2>/dev/null }
    APP_ID=$(read_profile com.apple.application-identifier || read_profile application-identifier)
    TEAM_ID=$(read_profile com.apple.developer.team-identifier)
    if [[ "$APP_ID" != *".$BUNDLE_ID" ]]; then
      echo "That provisioning profile is for ${APP_ID:-another app}, not $BUNDLE_ID." >&2; exit 1
    fi
    ENTITLEMENTS="$OUT/signing.entitlements"
    cp scripts/assets/AppStore.entitlements "$ENTITLEMENTS"
    /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $APP_ID" \
                            -c "Add :com.apple.developer.team-identifier string $TEAM_ID" "$ENTITLEMENTS"
    # iCloud, for syncing scripts (Settings → Storage → iCloud), when the profile allows it: an
    # ad-hoc copy can't carry it (macOS won't open an app claiming iCloud without a profile).
    if read_profile com.apple.developer.icloud-container-identifiers >/dev/null; then
      CONTAINER=iCloud.org.linelearner.LineLearner
      /usr/libexec/PlistBuddy -c "Add :com.apple.developer.icloud-container-identifiers array" \
                              -c "Add :com.apple.developer.icloud-container-identifiers:0 string $CONTAINER" \
                              -c "Add :com.apple.developer.ubiquity-container-identifiers array" \
                              -c "Add :com.apple.developer.ubiquity-container-identifiers:0 string $CONTAINER" \
                              -c "Add :com.apple.developer.icloud-services array" \
                              -c "Add :com.apple.developer.icloud-services:0 string CloudDocuments" \
                              -c "Add :com.apple.developer.icloud-container-environment string Production" "$ENTITLEMENTS"
    else
      echo "Note: that profile has no iCloud: this build can't sync scripts. Turn on iCloud for the App ID, then make the profile again." >&2
    fi
    rm -f "$PROFILE"
  fi
  # A real certificate gets Apple's timestamp; an ad-hoc signature can't have one.
  if [[ "$IDENTITY" == "-" ]]; then STAMP=(--timestamp=none); else STAMP=(--timestamp); fi
  codesign --force --sign "$IDENTITY" $STAMP --entitlements "$ENTITLEMENTS" "$APP" >/dev/null
  echo "Built $APP (Mac App Store variant, sandboxed)"
  # The installer package App Store Connect takes (upload it with Transporter).
  if [[ -n "$LL_INSTALLER_IDENTITY" ]]; then
    PKG="$OUT/Greenroom-$VERSION-$BUILD.pkg"
    rm -f "$PKG"
    productbuild --component "$APP" /Applications --sign "$LL_INSTALLER_IDENTITY" "$PKG" >/dev/null
    echo "Built $PKG"
  fi
else
  codesign --force --sign - --timestamp=none "$APP" >/dev/null
  echo "Built $APP"
fi
