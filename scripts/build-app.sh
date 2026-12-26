#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DEFAULT_VERSION="0.5.0"
if [[ -f "VERSION" ]]; then
    DEFAULT_VERSION="$(tr -d '[:space:]' < VERSION)"
fi

DEFAULT_BUILD="1"
if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    DEFAULT_BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
fi

BUILD_CONFIG="${BUILD_CONFIG:-release}"
APP_VERSION="${APP_VERSION:-$DEFAULT_VERSION}"
APP_BUILD="${APP_BUILD:-$DEFAULT_BUILD}"
UNIVERSAL="${UNIVERSAL:-0}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

APP_NAME="MountWatch"
CLI_NAME="mountwatch-cli"
APP_BUNDLE="dist/${APP_NAME}.app"
STAGE_BUNDLE="dist/.${APP_NAME}.app.staging"
CONTENTS_DIR="${STAGE_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cleanup() {
    rm -rf "$STAGE_BUNDLE"
}
trap cleanup EXIT

rm -rf "$STAGE_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ "$UNIVERSAL" == "1" ]]; then
    echo "Building ${APP_NAME} ${APP_VERSION} (${BUILD_CONFIG}, universal arm64+x86_64)..."
    swift build ${SWIFT_BUILD_FLAGS:-} --arch arm64 -c "$BUILD_CONFIG"
    swift build ${SWIFT_BUILD_FLAGS:-} --arch x86_64 -c "$BUILD_CONFIG"

    ARM_BIN="$(swift build ${SWIFT_BUILD_FLAGS:-} --arch arm64 -c "$BUILD_CONFIG" --show-bin-path)/${APP_NAME}"
    X86_BIN="$(swift build ${SWIFT_BUILD_FLAGS:-} --arch x86_64 -c "$BUILD_CONFIG" --show-bin-path)/${APP_NAME}"
    ARM_CLI_BIN="$(swift build ${SWIFT_BUILD_FLAGS:-} --arch arm64 -c "$BUILD_CONFIG" --show-bin-path)/${CLI_NAME}"
    X86_CLI_BIN="$(swift build ${SWIFT_BUILD_FLAGS:-} --arch x86_64 -c "$BUILD_CONFIG" --show-bin-path)/${CLI_NAME}"

    if [[ ! -x "$ARM_BIN" || ! -x "$X86_BIN" ]]; then
        echo "error: expected arm64 ($ARM_BIN) and x86_64 ($X86_BIN) binaries" >&2
        exit 1
    fi
    if [[ ! -x "$ARM_CLI_BIN" || ! -x "$X86_CLI_BIN" ]]; then
        echo "error: expected arm64 ($ARM_CLI_BIN) and x86_64 ($X86_CLI_BIN) CLI binaries" >&2
        exit 1
    fi

    lipo -create -output "${MACOS_DIR}/${APP_NAME}" "$ARM_BIN" "$X86_BIN"
    chmod +x "${MACOS_DIR}/${APP_NAME}"
    lipo -create -output "${MACOS_DIR}/${CLI_NAME}" "$ARM_CLI_BIN" "$X86_CLI_BIN"
    chmod +x "${MACOS_DIR}/${CLI_NAME}"

    ARCH_INFO="$(lipo -info "${MACOS_DIR}/${APP_NAME}")"
    echo "$ARCH_INFO"
    if [[ "$ARCH_INFO" != *"arm64"* || "$ARCH_INFO" != *"x86_64"* ]]; then
        echo "error: expected universal binary with arm64 and x86_64" >&2
        exit 1
    fi
else
    echo "Building ${APP_NAME} ${APP_VERSION} (${BUILD_CONFIG})..."
    swift build ${SWIFT_BUILD_FLAGS:-} -c "$BUILD_CONFIG"

    BIN_DIR="$(swift build ${SWIFT_BUILD_FLAGS:-} -c "$BUILD_CONFIG" --show-bin-path)"
    BIN_PATH="${BIN_DIR}/${APP_NAME}"
    CLI_BIN_PATH="${BIN_DIR}/${CLI_NAME}"
    if [[ ! -x "$BIN_PATH" ]]; then
        echo "error: built binary not found at $BIN_PATH" >&2
        exit 1
    fi
    if [[ ! -x "$CLI_BIN_PATH" ]]; then
        echo "error: built CLI binary not found at $CLI_BIN_PATH" >&2
        exit 1
    fi

    cp "$BIN_PATH" "${MACOS_DIR}/${APP_NAME}"
    chmod +x "${MACOS_DIR}/${APP_NAME}"
    cp "$CLI_BIN_PATH" "${MACOS_DIR}/${CLI_NAME}"
    chmod +x "${MACOS_DIR}/${CLI_NAME}"
fi

if [[ ! -f "Resources/AppIcon.icns" ]]; then
    swift scripts/generate-icon.swift
fi
cp "Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
if [[ -f "Resources/PrivacyInfo.xcprivacy" ]]; then
    cp "Resources/PrivacyInfo.xcprivacy" "${RESOURCES_DIR}/PrivacyInfo.xcprivacy"
fi
for loc_dir in Resources/Localization/*.lproj; do
    if [[ -d "$loc_dir" ]]; then
        cp -R "$loc_dir" "${RESOURCES_DIR}/"
    fi
done

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>MountWatch</string>
    <key>CFBundleExecutable</key>
    <string>MountWatch</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.popolque.MountWatch</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>de</string>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>io.github.popolque.MountWatch.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>mountwatch</string>
            </array>
        </dict>
    </array>
    <key>CFBundleName</key>
    <string>MountWatch</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSMultipleInstancesProhibited</key>
    <true/>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 PopolQue. MIT License.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>MountWatch sends drive alerts to the server you entered if it is on your local network.</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>MountWatch reads files on this drive to find silent corruption, and writes temporary files when you test the drive.</string>
</dict>
</plist>
PLIST

echo "Signing ${APP_BUNDLE}..."
if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
    codesign --force --sign - "${MACOS_DIR}/${CLI_NAME}"
    codesign --force --sign - "$STAGE_BUNDLE"
else
    codesign --force --options runtime --timestamp \
        --entitlements "Resources/MountWatch.entitlements" \
        --sign "$CODESIGN_IDENTITY" \
        "${MACOS_DIR}/${CLI_NAME}"
    codesign --force --options runtime --timestamp \
        --entitlements "Resources/MountWatch.entitlements" \
        --sign "$CODESIGN_IDENTITY" \
        "$STAGE_BUNDLE"
fi
codesign --verify --strict --verbose "$STAGE_BUNDLE"

mkdir -p dist
rm -rf "$APP_BUNDLE"
mv "$STAGE_BUNDLE" "$APP_BUNDLE"

echo "Built ${APP_BUNDLE}"
