#!/bin/zsh
# Runs the unit tests. With only the Command Line Tools (no Xcode), the Swift Testing macro plugin
# lives in a subdirectory the compiler doesn't search, and the SDK is picked by sdk.sh.
set -e
cd "$(dirname "$0")/.."
source scripts/sdk.sh
if ! xcode-select -p | grep -q Xcode.app; then
  PLUGINS="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
  swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
else
  swift test "$@"
fi
