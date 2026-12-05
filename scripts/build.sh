#!/bin/zsh
# Usage: scripts/build.sh [test|run]
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
case "${1:-build}" in
  test) xcodebuild -scheme CShot -destination "platform=macOS,arch=arm64" -derivedDataPath build -quiet test ;;
  run)  xcodebuild -scheme CShot -configuration Release -derivedDataPath build -quiet build
        pkill -x CShot || true
        open build/Build/Products/Release/CShot.app ;;
  *)    xcodebuild -scheme CShot -configuration Release -derivedDataPath build -quiet build ;;
esac
