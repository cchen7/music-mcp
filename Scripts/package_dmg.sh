#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="${DERIVED_DATA:-$ROOT/build/DerivedData}"
SOURCE_PACKAGES="${SOURCE_PACKAGES:-$ROOT/build/SourcePackages}"
DMG_WORK_DIR="$ROOT/build/dmg"
STAGE_DIR="$DMG_WORK_DIR/stage"

xcodebuild \
  -project "$ROOT/AgentDJ.xcodeproj" \
  -scheme AgentDJ \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  -clonedSourcePackagesDirPath "$SOURCE_PACKAGES" \
  -quiet \
  build

BUILT_APP="$DERIVED_DATA/Build/Products/Release/AgentDJ.app"
if [[ ! -d "$BUILT_APP" ]]; then
  echo "Error: Built Release app not found at $BUILT_APP" >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$BUILT_APP/Contents/Info.plist")"
DMG_NAME="AgentDJ-${VERSION}.dmg"
DMG_PATH="$DMG_WORK_DIR/$DMG_NAME"

rm -rf "$STAGE_DIR" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$STAGE_DIR"

ditto "$BUILT_APP" "$STAGE_DIR/AgentDJ.app"
ln -s /Applications "$STAGE_DIR/Applications"

SIGN_IDENTITY="${AGENTDJ_CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1 || true)"
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "Signing AgentDJ.app with Developer ID identity..."
  codesign \
    --force \
    --deep \
    --options runtime \
    --timestamp \
    --entitlements "$ROOT/App/AgentDJ.entitlements" \
    --sign "$SIGN_IDENTITY" \
    "$STAGE_DIR/AgentDJ.app"
fi

codesign --verify --deep --strict "$STAGE_DIR/AgentDJ.app"

hdiutil create \
  -volname "AgentDJ" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH" >/dev/null

if [[ -n "$SIGN_IDENTITY" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [[ -n "${AGENTDJ_NOTARY_PROFILE:-}" ]]; then
  echo "Submitting $DMG_NAME for Apple notarization..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$AGENTDJ_NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

rm -rf "$STAGE_DIR"
(cd "$DMG_WORK_DIR" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")

echo "DMG ready: $DMG_PATH"
cat "$DMG_PATH.sha256"
