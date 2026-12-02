#!/usr/bin/env bash
# Builds build/qTranslate.app from the Swift package.
#
#   scripts/build-app.sh                 # first "Apple Development" identity, else ad-hoc
#   SIGN_IDENTITY="Apple Development: …" scripts/build-app.sh
#
# With a real signing identity, macOS keeps the Accessibility permission across
# rebuilds; with ad-hoc signing you may need to re-grant it after each build.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
export QTRANSLATE_SDK="$(xcrun --sdk macosx --show-sdk-version)"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/qTranslate.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/qTranslate" "$APP/Contents/MacOS/qTranslate"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Prefer a stable "Apple Development" identity: macOS ties the Accessibility
# permission to the signature, and ad-hoc signatures change on every build.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
codesign --force --options runtime --sign "$SIGN_IDENTITY" --identifier com.qtranslate.app "$APP"
echo "Signed with: $SIGN_IDENTITY"
echo "Built $APP"
