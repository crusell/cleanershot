#!/bin/zsh
# Usage: scripts/build.sh [test|run]
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet

# CI runs as a background service without keychain access: sign ad-hoc there.
sign=()
[[ -n "${CI:-}" ]] && sign=(CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual)

case "${1:-build}" in
  test) xcodebuild -scheme CShot -destination "platform=macOS,arch=arm64" -derivedDataPath build -quiet "${sign[@]}" test ;;
  run)  xcodebuild -scheme CShot -configuration Release -derivedDataPath build -quiet "${sign[@]}" build
        pkill -x CShot || true
        open build/Build/Products/Release/CShot.app ;;
  *)    xcodebuild -scheme CShot -configuration Release -derivedDataPath build -quiet "${sign[@]}" build ;;
esac
