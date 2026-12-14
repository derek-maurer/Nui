#!/usr/bin/env bash
# Archive, Developer ID-sign, notarize and staple the macOS app.
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM="${NUI_TEAM_ID:-${APPLE_TEAM_ID:-}}"
IDENTITY="${NUI_SIGNING_IDENTITY:-Developer ID Application}"
SKIP_NOTARIZE="${NUI_SKIP_NOTARIZE:-0}"

if [[ -z "$TEAM" ]]; then
    echo "Set NUI_TEAM_ID to the Apple Developer team identifier." >&2
    exit 1
fi

OUT="build/release"
ARCHIVE="$OUT/Nui.xcarchive"
EXPORT="$OUT/export"
PLIST="$OUT/ExportOptions.plist"
mkdir -p "$OUT"
rm -rf "$ARCHIVE" "$EXPORT"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>teamID</key>
    <string>$TEAM</string>
    <key>destination</key>
    <string>export</string>
</dict>
</plist>
PLIST

xcodebuild \
    -project Nui.xcodeproj \
    -scheme Nui-macOS \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE" \
    DEVELOPMENT_TEAM="$TEAM" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="$IDENTITY" \
    ENABLE_HARDENED_RUNTIME=YES \
    archive

xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$EXPORT" \
    -exportOptionsPlist "$PLIST"

APP="$EXPORT/Nui.app"
[[ -d "$APP" ]] || { echo "The exported app is missing." >&2; exit 1; }
codesign --verify --deep --strict --verbose=2 "$APP"

ARCHS="$(lipo -archs "$APP/Contents/MacOS/Nui")"
case "$ARCHS" in
    *arm64*x86_64*|*x86_64*arm64*) ;;
    *) echo "Expected a universal binary, got: $ARCHS" >&2; exit 1 ;;
esac

ZIP="$OUT/Nui.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ "$SKIP_NOTARIZE" == "1" ]]; then
    echo "Signed (notarization skipped): $APP"
    echo "Zip: $ZIP"
    exit 0
fi

: "${NUI_NOTARY_APPLE_ID:?Set NUI_NOTARY_APPLE_ID for notarization.}"
: "${NUI_NOTARY_PASSWORD:?Set NUI_NOTARY_PASSWORD (app-specific password).}"
NOTARY_TEAM="${NUI_NOTARY_TEAM_ID:-$TEAM}"

xcrun notarytool submit "$ZIP" \
    --apple-id "$NUI_NOTARY_APPLE_ID" \
    --team-id "$NOTARY_TEAM" \
    --password "$NUI_NOTARY_PASSWORD" \
    --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl -a -vv "$APP"

echo "Notarized and stapled: $APP"
echo "Zip: $ZIP"
