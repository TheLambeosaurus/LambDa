#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

APP_PATH="${1:-$HOME/Applications/LambDa.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
SDK="$(xcrun --show-sdk-path)"
SOURCES=(
  ../Shared/LambDaCore/Sources/LambDaCore/ReliabilityCore.swift
  ../Shared/LambDaCore/Sources/LambDaCore/KnowledgeCore.swift
  ../Shared/LambDaCore/Sources/LambDaCore/SharedVisualCore.swift
  Sources/StorageAndLogs.swift
  Sources/PowerTools.swift
  Sources/AppleEcosystemTools.swift
  Sources/SubAgentAndBenchmark.swift
  Sources/CommandAndOnboarding.swift
  Sources/WritingCanvas.swift
  Sources/DeskPowerFeatures.swift
  Sources/Chat.swift Sources/Models.swift Sources/CloudProviders.swift
  Sources/AppleOnDevice.swift Sources/AgentBrowser.swift
  Sources/Tools.swift Sources/RepoMap.swift Sources/VoiceInput.swift
  Sources/MCPClient.swift Sources/Updater.swift Sources/TerminalSession.swift
  Sources/Engine.swift Sources/Markdown.swift Sources/VisualStudio.swift Sources/Inspector.swift
  Sources/ModelManager.swift Sources/QuickAsk.swift Sources/CompareView.swift
  Sources/Web.swift
)

rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"

cp Assets/LambDa.icns "$APP_PATH/Contents/Resources/"
cp Sources/web.py "$APP_PATH/Contents/Resources/"

TMP_BUILD="$(mktemp -d)"
trap 'rm -rf "$TMP_BUILD"' EXIT

# Build Universal Binary (Apple Silicon arm64 + Intel x86_64) targeting macOS 14.0+
swiftc -O -parse-as-library -sdk "$SDK" -target arm64-apple-macos14.0 "${SOURCES[@]}" -o "$TMP_BUILD/LambDa-arm64"
swiftc -O -parse-as-library -sdk "$SDK" -target x86_64-apple-macos14.0 "${SOURCES[@]}" -o "$TMP_BUILD/LambDa-x86_64"
lipo -create "$TMP_BUILD/LambDa-arm64" "$TMP_BUILD/LambDa-x86_64" -output "$APP_PATH/Contents/MacOS/LambDa"
chmod +x "$APP_PATH/Contents/MacOS/LambDa"

cat >"$APP_PATH/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>LambDa</string>
<key>CFBundleDisplayName</key><string>LambDa</string>
<key>CFBundleIdentifier</key><string>com.trentonrobison.lambda</string>
<key>CFBundleExecutable</key><string>LambDa</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>LambDa.icns</string>
<key>CFBundleVersion</key><string>26</string>
<key>CFBundleShortVersionString</key><string>7.0</string>
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleURLName</key><string>com.trentonrobison.lambda</string>
    <key>CFBundleURLSchemes</key><array><string>lambda</string></array>
  </dict>
</array>
<key>NSServices</key>
<array>
  <dict>
    <key>NSMenuItem</key>
    <dict>
      <key>default</key><string>Ask LambDa</string>
    </dict>
    <key>NSMessage</key><string>askLambDaFromService</string>
    <key>NSPortName</key><string>LambDa</string>
    <key>NSSendTypes</key>
    <array>
      <string>public.utf8-plain-text</string>
      <string>public.file-url</string>
    </array>
  </dict>
</array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
<key>NSMicrophoneUsageDescription</key><string>LambDa uses your microphone for optional on-device push-to-talk voice dictation.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>LambDa uses Apple on-device speech recognition to transcribe voice prompts and voice memos privately on your Mac.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>LambDa optionally reads upcoming events and schedules new events in Apple Calendar only when you ask and approve.</string>
<key>NSRemindersFullAccessUsageDescription</key><string>LambDa optionally reads and adds Apple Reminders only when you ask and approve.</string>
<key>NSLocalNetworkUsageDescription</key><string>LambDa optionally advertises your local Ollama server over home Wi-Fi so LambDa on your iPhone can discover it in one tap.</string>
<key>NSBonjourServices</key><array><string>_lambda-ollama._tcp</string><string>_ollama._tcp</string></array>
</dict></plist>
EOF

if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --deep --sign - "$APP_PATH"
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_PATH"
fi

echo "Built Universal $APP_PATH (7.0 build 26, macOS 14.0+, arm64 + x86_64)"
