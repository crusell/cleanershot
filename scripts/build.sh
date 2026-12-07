#!/bin/zsh
# Usage: scripts/build.sh [test|run]
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet

# Extra xcodebuild settings, e.g. XCODEBUILD_ARGS="CODE_SIGN_IDENTITY=-" (CI sets this; see ci.yml).
sign=(${=XCODEBUILD_ARGS:-})

case "${1:-build}" in
  test) xcodebuild -scheme CShot -destination "platform=macOS,arch=arm64" -derivedDataPath build -quiet "${sign[@]}" test ;;
  run)  xcodebuild -scheme CShot -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath build -quiet "${sign[@]}" build
        pkill -x CleanerShot && sleep 1 || true   # let Launch Services see the old copy exit
        open build/Build/Products/Release/CleanerShot.app ;;
  *)    xcodebuild -scheme CShot -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath build -quiet "${sign[@]}" build ;;
esac
