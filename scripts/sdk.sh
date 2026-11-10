# Sourced by build.sh and test.sh. With only the Command Line Tools installed, the macOS 27 SDK's
# SwiftUI macros (@State) have no plugin, so we compile against the macOS 26 SDK instead — the app
# still runs on macOS 27. With full Xcode installed (or SDKROOT set), nothing changes.
if [[ -z "$SDKROOT" ]] && ! xcode-select -p | grep -q Xcode.app; then
  SDK=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)
  [[ -n "$SDK" ]] && export SDKROOT="$SDK"
fi
