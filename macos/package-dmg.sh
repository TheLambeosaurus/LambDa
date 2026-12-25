#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

VERSION="7.0"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
DIST_DIR="$(cd .. && pwd)/Dist"
STAGE_DIR="$(mktemp -d)"
DMG_RW="$STAGE_DIR/LambDa-rw.dmg"
DMG_FINAL="$DIST_DIR/LambDa-${VERSION}.dmg"
ZIP_FINAL="$DIST_DIR/LambDa-${VERSION}.zip"
MOUNT_POINT="/Volumes/LambDa"

cleanup() {
    if [ -d "$MOUNT_POINT" ]; then
        hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

mkdir -p "$DIST_DIR"
rm -f "$DIST_DIR"/LambDa-*.dmg "$DIST_DIR"/LambDa-*.zip

./build.sh "$STAGE_DIR/LambDa.app"
rm -rf "$HOME/Applications/LambDa.app"
ditto "$STAGE_DIR/LambDa.app" "$HOME/Applications/LambDa.app"

CONTENT_DIR="$STAGE_DIR/dmg-content"
mkdir -p "$CONTENT_DIR/.background"
ditto "$STAGE_DIR/LambDa.app" "$CONTENT_DIR/LambDa.app"
ln -s /Applications "$CONTENT_DIR/Applications"
if [ -f "Assets/DMGBackground.png" ]; then
    cp "Assets/DMGBackground.png" "$CONTENT_DIR/.background/background.png"
fi

cat >"$CONTENT_DIR/How to Install.txt" <<'EOF'
LambDa 7.0 — Private Everyday Companion, Parallel Sub-Agents & Pro Workstation!
===============================================================================

REQUIREMENTS
- macOS 14.0 (Sonoma) or newer (Apple Silicon or Intel Mac)
- Built-in Apple On-Device Intelligence: Apple Silicon + macOS 26+

STEP 1 — INSTALL THE APP
Drag "LambDa.app" onto the "Applications" folder icon.

STEP 2 — FIRST LAUNCH (macOS Security Notice)
Because LambDa is shared directly rather than through the Mac App Store,
macOS may show a one-time notice on first open:
  1. Double-click "LambDa" in Applications.
  2. If macOS says it cannot verify the developer, click "Done", then open:
     System Settings -> Privacy & Security -> scroll down -> click "Open Anyway".
  (Or run in Terminal:  xattr -cr "/Applications/LambDa.app" )

STEP 3 — PICK PRIVATE ON-DEVICE OR FREE ONLINE AI (Cmd+M)

Option A — Built-In Apple On-Device (100% Private · Zero Downloads):
  On Apple Silicon Macs running macOS 26+ with Apple Intelligence enabled,
  pick "Apple On-Device" for a hardware-sandboxed private AI with zero
  downloads, zero API keys, and zero cloud logging.

Option B — 100% Private Local Ollama Models + Optional Live Web Research:
  Click "1-Click Install Ollama" right inside LambDa (or install from
  https://ollama.com/download), then press Cmd+M -> "Offline (Local)" to
  download local coding & everyday models (Gemma 4, Qwen 3.5, DeepSeek R1).
  With "Web On" enabled in the composer, local models can search public docs,
  Stack Overflow, Wikipedia, GitHub & news while keeping your chat & files
  private on your Mac — click "Web On" to switch to strict Air-Gapped mode anytime.

Option C — Free Online Cloud AI (30 seconds, no credit card):
  Press Cmd+M -> "Free Online" for Gemini, OpenRouter Free, Groq, GitHub
  Models, Cerebras & Mistral. Clear Privacy Badges show which free tiers
  may log prompts (amber) vs API no-training (blue) vs Private On-Device (green).

TIP FOR FAMILY & EVERYDAY USE
Switch the top toggle to "Everyday" for a clean, calm chat experience with
voice dictation, photo help, and one-tap Read Aloud — or switch to "Code" for
the full 3-pane coding workstation, Stateful Terminal, Mini-IDE, Repo Map & MCP!
EOF

hdiutil create \
    -volname "LambDa" \
    -srcfolder "$CONTENT_DIR" \
    -fs HFS+ \
    -size 40m \
    -ov -format UDRW \
    "$DMG_RW" >/dev/null

if [ -d "$MOUNT_POINT" ]; then
    hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
fi

ATTACH_OUT="$(hdiutil attach -readwrite -noverify "$DMG_RW")"
MOUNT_POINT="$(echo "$ATTACH_OUT" | awk '/\/Volumes\//{sub(/^.*\/Volumes\//,"/Volumes/"); print; exit}')"
VOL_NAME="$(basename "$MOUNT_POINT")"
sleep 1

cp Assets/LambDa.icns "$MOUNT_POINT/.VolumeIcon.icns"
SetFile -a C "$MOUNT_POINT" 2>/dev/null || true

osascript <<OSA 2>/dev/null || true
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {180, 140, 860, 560}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 108
        set text size of viewOptions to 13
        try
            set background picture of viewOptions to file ".background:background.png"
        end try
        set position of item "LambDa.app" of container window to {175, 210}
        set position of item "Applications" of container window to {505, 210}
        set position of item "How to Install.txt" of container window to {340, 348}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
OSA

cp Assets/LambDa.icns "$MOUNT_POINT/.VolumeIcon.icns"
SetFile -a C "$MOUNT_POINT" 2>/dev/null || true

sync
hdiutil detach "$MOUNT_POINT" >/dev/null

hdiutil convert "$DMG_RW" -format UDZO -imagekey zlib-level=9 -o "$DMG_FINAL" >/dev/null
ditto -c -k --sequesterRsrc --keepParent "$STAGE_DIR/LambDa.app" "$ZIP_FINAL"

if [ -n "$NOTARY_PROFILE" ] && [ "${SIGN_IDENTITY:--}" != "-" ]; then
    echo "Signing & notarizing DMG with profile $NOTARY_PROFILE..."
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_FINAL"
    xcrun notarytool submit "$DMG_FINAL" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_FINAL"
    xcrun notarytool submit "$ZIP_FINAL" --keychain-profile "$NOTARY_PROFILE" --wait
fi

echo "Packaged LambDa ${VERSION}:"
ls -lh "$DMG_FINAL" "$ZIP_FINAL"
file "$HOME/Applications/LambDa.app/Contents/MacOS/LambDa"
