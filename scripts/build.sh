#!/bin/zsh
# Builds Line Learner (see sdk.sh for the SDK it picks). With full Xcode, plain `swift build` works.
set -e
cd "$(dirname "$0")/.."
source scripts/sdk.sh
swift build "$@"
