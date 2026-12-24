#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-4.0.1}"

if ! command -v gh >/dev/null 2>&1; then
    echo "GitHub CLI (gh) not found. Install with: brew install gh && gh auth login"
    exit 1
fi

./package-dmg.sh

DMG="../Dist/LambDa-${VERSION}.dmg"
ZIP="../Dist/LambDa-${VERSION}.zip"
TAG="v${VERSION}"

gh release create "$TAG" "$DMG" "$ZIP" \
    --repo "$REPO" \
    --title "LambDa ${VERSION}" \
    --notes "LambDa ${VERSION}: Major reliability & resilience upgrade across Universal macOS 14.0+ and iPhone/iPad (iOS 17.0+). Adds shared LambDaCore package, token-aware context budgeting & older tool-output pruning, inter-token stream stall watchdogs + automatic HTTP 429/5xx backoff retries + 1-click Retry on Another Model, strict tool-call JSON validation & loop breaking, Shadow DOM + same-origin iframe + MutationObserver DOM-settle + annotated vision screenshots in the Live Browser, off-main-thread atomic persistence with rolling chats.json.bak auto-recovery & external attachment files, per-thread run isolation unlocking sidebar thread switching during streams, Apple Keychain API key storage on macOS & iOS, and redacted local diagnostic logging."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
