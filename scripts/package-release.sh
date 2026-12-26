#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DEFAULT_VERSION="0.5.0"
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

submit_notary() {
    local target_path="$1"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "$target_path" --keychain-profile "$NOTARY_PROFILE" --wait
    elif [[ -n "${APPLE_API_KEY_PATH:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]]; then
        xcrun notarytool submit "$target_path" --key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" --wait
    elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
        xcrun notarytool submit "$target_path" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --wait
    else
        return 1
    fi
}

SHOULD_NOTARIZE=0
if [[ "${CODESIGN_IDENTITY:-'-'}" != "-" ]]; then
    if [[ -n "${NOTARY_PROFILE:-}" ]] \
        || [[ -n "${APPLE_API_KEY_PATH:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]] \
        || [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
        SHOULD_NOTARIZE=1
    fi
fi

echo "Creating ${ZIP_PATH}..."
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

if [[ "$SHOULD_NOTARIZE" == "1" ]]; then
    echo "Notarizing ${APP_BUNDLE}..."
    submit_notary "$ZIP_PATH"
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

if [[ "$SHOULD_NOTARIZE" == "1" ]]; then
    echo "Notarizing ${DMG_PATH}..."
    submit_notary "$DMG_PATH"
    xcrun stapler staple "$DMG_PATH"
fi

echo "Generating dist/SHA256SUMS.txt..."
(
    cd dist
    shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

cat dist/SHA256SUMS.txt
