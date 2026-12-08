#!/bin/zsh
# The App Store screenshots, made in hidden simulators (no Simulator window opens):
#   ./appstore/screenshots.sh            → appstore/screenshots/<device>/NN-name.png
# Devices: the 6.9" iPhone and 13" iPad sizes App Store Connect asks for. Each run starts from a
# fresh install (the app is removed from that simulator first), with the status bar at 9:41.
set -e
cd "$(dirname "$0")/.."
OUT="$PWD/appstore/screenshots"
DEVICES=("iPhone 18 Pro Max" "iPad Pro 13-inch (M5)")

for DEVICE in $DEVICES; do
  ID=$(xcrun simctl list devices available | grep -F "    $DEVICE (" | head -1 | grep -oE '[0-9A-F-]{36}')
  if [[ -z "$ID" ]]; then echo "No simulator called $DEVICE: add one in Xcode → Window → Devices and Simulators." >&2; exit 1; fi
  echo "== $DEVICE"
  xcrun simctl boot "$ID" 2>/dev/null || true
  xcrun simctl bootstatus "$ID" -b >/dev/null
  xcrun simctl uninstall "$ID" org.linelearner.LineLearner 2>/dev/null || true
  xcrun simctl ui "$ID" appearance light
  xcrun simctl status_bar "$ID" override --time 9:41 --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName ""
  RAW=$(mktemp -d)
  (cd Mobile && TEST_RUNNER_LL_SHOTS="$RAW" xcodebuild test -project LineLearner.xcodeproj -scheme LineLearnerApp \
    -destination "platform=iOS Simulator,id=$ID" -only-testing:LineLearnerUITests/AppStoreScreenshots/testScreenshots \
    -quiet)
  FOLDER="$OUT/${DEVICE//[^A-Za-z0-9]/-}"
  mkdir -p "$FOLDER"
  cp "$RAW"/*.png "$FOLDER/"
  xcrun simctl status_bar "$ID" clear
  echo "→ $FOLDER"
done
