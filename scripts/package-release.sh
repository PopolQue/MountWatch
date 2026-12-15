#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DEFAULT_VERSION="0.2.4"
if [[ -f "VERSION" ]]; then
    DEFAULT_VERSION="$(tr -d '[:space:]' < VERSION)"
fi
APP_VERSION="${APP_VERSION:-$DEFAULT_VERSION}"

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
    UNIVERSAL=1 BUILD_CONFIG=release APP_VERSION="$APP_VERSION" ./scripts/build-app.sh
fi

APP_BUNDLE="dist/MountWatch.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "error: ${APP_BUNDLE} not found" >&2
    exit 1
fi

ZIP_NAME="MountWatch-${APP_VERSION}-universal.zip"
DMG_NAME="MountWatch-${APP_VERSION}-universal.dmg"
ZIP_PATH="dist/${ZIP_NAME}"
DMG_PATH="dist/${DMG_NAME}"
STAGING_DIR="dist/.dmg-staging"

rm -f "$ZIP_PATH" "$DMG_PATH" "dist/SHA256SUMS.txt"
rm -rf "$STAGING_DIR"

echo "Creating ${ZIP_PATH}..."
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

if [[ -n "${NOTARY_PROFILE:-}" && "${CODESIGN_IDENTITY:-'-'}" != "-" ]]; then
    echo "Notarizing ${APP_BUNDLE} with profile ${NOTARY_PROFILE}..."
    xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP_BUNDLE"
    rm -f "$ZIP_PATH"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
fi

echo "Creating ${DMG_PATH}..."
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "${STAGING_DIR}/MountWatch.app"
ln -s /Applications "${STAGING_DIR}/Applications"
/usr/bin/hdiutil create \
    -volname "MountWatch ${APP_VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"
rm -rf "$STAGING_DIR"

if [[ -n "${NOTARY_PROFILE:-}" && "${CODESIGN_IDENTITY:-'-'}" != "-" ]]; then
    echo "Notarizing ${DMG_PATH}..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
fi

echo "Generating dist/SHA256SUMS.txt..."
(
    cd dist
    shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

cat dist/SHA256SUMS.txt
