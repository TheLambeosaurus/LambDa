#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DIST_DIR="$(cd .. && pwd)/Dist"
mkdir -p "$DIST_DIR"

if [ "${1:-}" = "--archive" ]; then
    ARCHIVE_PATH="$DIST_DIR/LambDa-iOS-7.0.xcarchive"
    rm -rf "$ARCHIVE_PATH"
    echo "Archiving LambDa iOS 7.0 (including Share Extension) for TestFlight..."
    xcodebuild -project LambDa.xcodeproj \
        -scheme LambDa \
        -configuration Release \
        -destination 'generic/platform=iOS' \
        -archivePath "$ARCHIVE_PATH" \
        -allowProvisioningUpdates \
        archive
    echo ""
    echo "Archive created at: $ARCHIVE_PATH"
    echo "Opening in Xcode Organizer — click 'Distribute App' -> 'TestFlight & App Store'!"
    open "$ARCHIVE_PATH"
    exit 0
fi

echo "=== Paired Physical iPhones ==="
xcrun devicectl list devices | grep -E "Name|---|physical" || true
echo ""

TARGET="${1:-}"
if [ -z "$TARGET" ]; then
    echo "Usage:"
    echo "  ./install-iphone.sh \"<Device Name or UDID>\"   # Build & install directly onto an iPhone"
    echo "  ./install-iphone.sh --archive                 # Build TestFlight .xcarchive & open Xcode Organizer"
    echo ""
    echo "Example:"
    echo "  ./install-iphone.sh \"trenton’s iPhone\""
    echo "  ./install-iphone.sh \"Kate’s iPhone\""
    exit 0
fi

DERIVED="$(mktemp -d)"
trap 'rm -rf "$DERIVED"' EXIT

echo "Building LambDa iOS 7.0 + Share Extension for device '$TARGET'..."
xcodebuild -project LambDa.xcodeproj \
    -scheme LambDa \
    -configuration Release \
    -destination "platform=iOS,name=$TARGET" \
    -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates \
    build

APP_BUNDLE="$DERIVED/Build/Products/Release-iphoneos/LambDa.app"
if [ ! -d "$APP_BUNDLE" ]; then
    echo "Error: Built LambDa.app not found at $APP_BUNDLE"
    exit 1
fi

echo "Installing LambDa 7.0 onto '$TARGET'..."
xcrun devicectl device install app --device "$TARGET" "$APP_BUNDLE"
echo "Installed LambDa 7.0 on $TARGET! Tap LambDa on the Home Screen to open."
