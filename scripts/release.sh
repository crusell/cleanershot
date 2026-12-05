#!/bin/zsh
# Builds a Developer ID signed, notarized CleanerShot.dmg + CleanerShot.zip in build/release/.
# Usage: scripts/release.sh [--no-notarize]
# One-time setup: Developer ID Application certificate in the login keychain, and
#   xcrun notarytool store-credentials cshot-notary --apple-id <id> --team-id W6GD3S4634
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM=W6GD3S4634
PROFILE=cshot-notary
OUT=build/release
APP=$OUT/CleanerShot.app
notarize=${1:-}

xcodegen generate --quiet
rm -rf $OUT && mkdir -p $OUT
xcodebuild -scheme CShot -configuration Release -destination "generic/platform=macOS" -derivedDataPath build -quiet \
  DEVELOPMENT_TEAM=$TEAM CODE_SIGN_IDENTITY="Developer ID Application" OTHER_CODE_SIGN_FLAGS=--timestamp build
ditto build/Build/Products/Release/CleanerShot.app $APP

# Sparkle's helpers ship with Sparkle's signature; re-sign inside-out with ours (notarization requires it),
# then re-sign the app with its entitlements.
ID="Developer ID Application: Cristoffer Crusell ($TEAM)"
sp=$APP/Contents/Frameworks/Sparkle.framework/Versions/B
resign() { codesign -f -s "$ID" -o runtime --timestamp "$@"; }
resign $sp/XPCServices/Installer.xpc
resign --preserve-metadata=entitlements $sp/XPCServices/Downloader.xpc
resign $sp/Autoupdate
resign $sp/Updater.app
resign $APP/Contents/Frameworks/Sparkle.framework
resign --entitlements CShot/CShot.entitlements $APP

codesign --verify --strict --deep $APP
codesign -d --entitlements - $APP 2>/dev/null | grep -q get-task-allow && { echo "get-task-allow present"; exit 1; }
version=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)

submit() { xcrun notarytool submit "$1" --keychain-profile $PROFILE --wait; }

if [[ $notarize != --no-notarize ]]; then
  ditto -c -k --keepParent $APP $OUT/upload.zip
  submit $OUT/upload.zip
  rm $OUT/upload.zip
  xcrun stapler staple $APP
fi

# Zip of the stapled app, and a DMG with an Applications shortcut.
ditto -c -k --keepParent $APP "$OUT/CleanerShot-$version.zip"
stage=$(mktemp -d)
ditto $APP $stage/CleanerShot.app
ln -s /Applications $stage/Applications
hdiutil create -quiet -volname CleanerShot -srcfolder $stage -format UDZO "$OUT/CleanerShot-$version.dmg"
rm -rf $stage
codesign --sign "$ID" --timestamp "$OUT/CleanerShot-$version.dmg"

if [[ $notarize != --no-notarize ]]; then
  submit "$OUT/CleanerShot-$version.dmg"
  xcrun stapler staple "$OUT/CleanerShot-$version.dmg"
  spctl -a -vv -t install "$OUT/CleanerShot-$version.dmg"
fi
# Sparkle feed: one item pointing at this release's zip, signed with the EdDSA key in the login keychain
# (account "cshot", made with generate_keys). Uploaded as a release asset; SUFeedURL points at the latest one.
feed=$(mktemp -d)
cp "$OUT/CleanerShot-$version.zip" $feed/
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast --account cshot \
  --download-url-prefix "https://github.com/crusell/cleanershot/releases/download/v$version/" \
  --full-release-notes-url "https://github.com/crusell/cleanershot/releases/tag/v$version" \
  --link https://github.com/crusell/cleanershot -o $OUT/appcast.xml $feed
rm -rf $feed

# Stable names for the "latest" link: github.com/crusell/cleanershot/releases/latest/download/CleanerShot.dmg
# (CShot.dmg too, so links from before the rename keep working).
cp "$OUT/CleanerShot-$version.dmg" $OUT/CleanerShot.dmg
cp "$OUT/CleanerShot-$version.zip" $OUT/CleanerShot.zip
cp "$OUT/CleanerShot-$version.dmg" $OUT/CShot.dmg
ls -lh $OUT
