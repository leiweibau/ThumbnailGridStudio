#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE_NAME="Thumbnail Grid Studio"
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
DIST_DIR="${TGS_DIST_DIR:-$ROOT_DIR/dist}"
APP_DIR="$DIST_DIR/$APP_BUNDLE_NAME.app"
ZIP_PATH="$DIST_DIR/ThumbnailGridStudio-$APP_VERSION-macOS-universal.zip"
NOTARY_PROFILE="${NOTARY_PROFILE:-ThumbnailGridStudio}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"

detect_signing_identity() {
  local identities
  local identity_count

  identities="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p')"
  identity_count="$(printf '%s\n' "$identities" | sed '/^$/d' | wc -l | tr -d ' ')"

  if [ "$identity_count" -eq 1 ]; then
    printf '%s\n' "$identities"
    return
  fi

  if [ "$identity_count" -eq 0 ]; then
    echo "No valid 'Developer ID Application' identity with private key was found." >&2
  else
    echo "Multiple Developer ID Application identities were found:" >&2
    printf '%s\n' "$identities" >&2
    echo "Set SIGNING_IDENTITY to select one." >&2
  fi
  return 1
}

if [ -z "$SIGNING_IDENTITY" ]; then
  SIGNING_IDENTITY="$(detect_signing_identity)"
fi

if ! security find-identity -v -p codesigning | grep -F "\"$SIGNING_IDENTITY\"" >/dev/null; then
  echo "Signing identity is not available: $SIGNING_IDENTITY" >&2
  exit 1
fi

echo "Validating notary credentials profile: $NOTARY_PROFILE"
xcrun notarytool history \
  --keychain-profile "$NOTARY_PROFILE" \
  --output-format json >/dev/null

bash "$ROOT_DIR/Scripts/package-app.sh"

sign_nested_executable() {
  local path="$1"
  local identifier="$2"

  codesign \
    --force \
    --sign "$SIGNING_IDENTITY" \
    --identifier "$identifier" \
    --options runtime \
    --timestamp \
    "$path"
}

xattr -cr "$APP_DIR"

sign_nested_executable \
  "$APP_DIR/Contents/Resources/Tools/x86_64/ffmpeg" \
  "local.thumbnailgridstudio.ffmpeg.x86_64"
sign_nested_executable \
  "$APP_DIR/Contents/Resources/Tools/x86_64/ffprobe" \
  "local.thumbnailgridstudio.ffprobe.x86_64"
sign_nested_executable \
  "$APP_DIR/Contents/Resources/Tools/arm64/ffmpeg" \
  "local.thumbnailgridstudio.ffmpeg.arm64"
sign_nested_executable \
  "$APP_DIR/Contents/Resources/Tools/arm64/ffprobe" \
  "local.thumbnailgridstudio.ffprobe.arm64"
sign_nested_executable \
  "$APP_DIR/Contents/MacOS/thumbnail-grid-studio-cli" \
  "local.thumbnailgridstudio.cli"

codesign \
  --force \
  --sign "$SIGNING_IDENTITY" \
  --options runtime \
  --timestamp \
  "$APP_DIR"

codesign --verify --deep --strict --verbose=2 "$APP_DIR"

rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

NOTARY_RESULT="$(mktemp -t thumbnailgridstudio-notary)"
trap 'rm -f "$NOTARY_RESULT"' EXIT

echo "Submitting $ZIP_PATH for notarization"
if ! xcrun notarytool submit "$ZIP_PATH" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait \
  --timeout 30m \
  --output-format plist >"$NOTARY_RESULT"; then
  plutil -p "$NOTARY_RESULT" >&2 || cat "$NOTARY_RESULT" >&2
  exit 1
fi

NOTARY_STATUS="$(plutil -extract status raw -o - "$NOTARY_RESULT")"
NOTARY_ID="$(plutil -extract id raw -o - "$NOTARY_RESULT")"
plutil -p "$NOTARY_RESULT"

if [ "$NOTARY_STATUS" != "Accepted" ]; then
  echo "Notarization failed with status: $NOTARY_STATUS" >&2
  xcrun notarytool log "$NOTARY_ID" \
    --keychain-profile "$NOTARY_PROFILE" >&2 || true
  exit 1
fi

xcrun stapler staple --verbose "$APP_DIR"
xcrun stapler validate --verbose "$APP_DIR"
spctl --assess --type execute --verbose=4 "$APP_DIR"

# Recreate the archive so the distributed app contains the stapled ticket.
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

codesign --verify --deep --strict --verbose=2 "$APP_DIR"
shasum -a 256 "$ZIP_PATH"

echo "Created signed and notarized app: $APP_DIR"
echo "Created signed and notarized archive: $ZIP_PATH"
