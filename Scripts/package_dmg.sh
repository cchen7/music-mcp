#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="${DERIVED_DATA:-$ROOT/build/DerivedData}"
SOURCE_PACKAGES="${SOURCE_PACKAGES:-$ROOT/build/SourcePackages}"
DMG_WORK_DIR="$ROOT/build/dmg"
ARCHIVE_PATH="$DMG_WORK_DIR/AgentDJ.xcarchive"
NOTARIZED_DIR="$DMG_WORK_DIR/notarized"
STAGE_DIR="$DMG_WORK_DIR/stage"
UPLOAD_PLIST="$DMG_WORK_DIR/ExportOptions-Upload.plist"
TMP_DMG_PATH=""

cleanup() {
  rm -rf "$ARCHIVE_PATH" "$NOTARIZED_DIR" "$STAGE_DIR" "$UPLOAD_PLIST"
  if [[ -n "$TMP_DMG_PATH" && -f "$TMP_DMG_PATH" ]]; then
    rm -f "$TMP_DMG_PATH"
  fi
}
trap cleanup EXIT

TEAM_ID="${AGENTDJ_DEVELOPMENT_TEAM:-}"
if [[ -z "$TEAM_ID" && -f "$ROOT/Config/Local.xcconfig" ]]; then
  TEAM_ID="$(awk -F'=' '/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=/ {sub(/\/\/.*/, "", $2); gsub(/[[:space:]]/, "", $2); print $2}' "$ROOT/Config/Local.xcconfig" | tail -n 1)"
fi
if [[ -z "$TEAM_ID" ]]; then
  echo "Error: DEVELOPMENT_TEAM is required for Developer ID signing and Apple notarization." >&2
  echo "Set DEVELOPMENT_TEAM in Config/Local.xcconfig or pass AGENTDJ_DEVELOPMENT_TEAM." >&2
  exit 1
fi

cleanup
mkdir -p "$DMG_WORK_DIR"

echo "1/4 Archiving universal Release build with Hardened Runtime..."
xcodebuild \
  -project "$ROOT/AgentDJ.xcodeproj" \
  -scheme AgentDJ \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  -clonedSourcePackagesDirPath "$SOURCE_PACKAGES" \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  ENABLE_HARDENED_RUNTIME=YES \
  -quiet \
  archive

cat > "$UPLOAD_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${TEAM_ID}</string>
	<key>destination</key>
	<string>upload</string>
</dict>
</plist>
EOF

echo "2/4 Uploading Developer ID archive to Apple Notary Service..."
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$UPLOAD_PLIST" \
  -allowProvisioningUpdates

echo "3/4 Exporting notarized & stapled AgentDJ.app..."
MAX_ATTEMPTS=30
for attempt in $(seq 1 "$MAX_ATTEMPTS"); do
  rm -rf "$NOTARIZED_DIR"
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE_PATH" -exportPath "$NOTARIZED_DIR" >/dev/null 2>&1; then
    break
  fi
  if [[ "$attempt" -eq "$MAX_ATTEMPTS" ]]; then
    echo "Error: Timed out waiting for Apple Notary Service to complete." >&2
    xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE_PATH" -exportPath "$NOTARIZED_DIR"
    exit 1
  fi
  echo "Waiting 10s for Apple Notary Service processing ($attempt/$MAX_ATTEMPTS)..."
  sleep 10
done

NOTARIZED_APP="$NOTARIZED_DIR/AgentDJ.app"
if [[ ! -d "$NOTARIZED_APP" ]]; then
  echo "Error: Notarized AgentDJ.app not found at $NOTARIZED_APP" >&2
  exit 1
fi

codesign --verify --deep --strict "$NOTARIZED_APP"
xcrun stapler validate "$NOTARIZED_APP"

if ! SPCTL_OUT="$(spctl -a -vvv -t exec "$NOTARIZED_APP" 2>&1)" || [[ "$SPCTL_OUT" != *"Notarized Developer ID"* ]]; then
  echo "Error: Gatekeeper spctl did not confirm 'Notarized Developer ID':" >&2
  echo "${SPCTL_OUT:-<no output>}" >&2
  exit 1
fi
echo "Gatekeeper check passed: Notarized Developer ID"

if command -v syspolicy_check >/dev/null 2>&1; then
  syspolicy_check distribution "$NOTARIZED_APP"
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$NOTARIZED_APP/Contents/Info.plist")"
DMG_NAME="AgentDJ-${VERSION}.dmg"
DMG_PATH="$DMG_WORK_DIR/$DMG_NAME"
TMP_DMG_PATH="$DMG_WORK_DIR/.tmp-${DMG_NAME}"

echo "4/4 Packaging $DMG_NAME..."
rm -rf "$STAGE_DIR" "$TMP_DMG_PATH" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$STAGE_DIR"
ditto "$NOTARIZED_APP" "$STAGE_DIR/AgentDJ.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "AgentDJ" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$TMP_DMG_PATH" >/dev/null

if [[ -n "${AGENTDJ_NOTARY_PROFILE:-}" ]]; then
  SIGN_IDENTITY="${AGENTDJ_CODESIGN_IDENTITY:-}"
  if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep "(${TEAM_ID})" | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1 || true)"
  fi
  if [[ -z "$SIGN_IDENTITY" ]]; then
    echo "Error: Developer ID Application certificate for team ${TEAM_ID} not found for outer DMG signing." >&2
    exit 1
  fi
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$TMP_DMG_PATH"
  echo "Notarizing and stapling outer disk image $DMG_NAME..."
  xcrun notarytool submit "$TMP_DMG_PATH" --keychain-profile "$AGENTDJ_NOTARY_PROFILE" --wait
  xcrun stapler staple "$TMP_DMG_PATH"
fi

mv -f "$TMP_DMG_PATH" "$DMG_PATH"
TMP_DMG_PATH=""
(cd "$DMG_WORK_DIR" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")

echo "Notarized DMG ready: build/dmg/$DMG_NAME"
cat "$DMG_PATH.sha256"
