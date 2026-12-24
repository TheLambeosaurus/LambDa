#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-3.3}"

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
    --notes "Universal macOS 14.0+ build (Apple Silicon & Intel) + matching iPhone & iPad app (ios/) of LambDa ${VERSION}. New in 3.3: Agentic Live Web Research for Local Models — local Ollama models can now autonomously call web_search (Stack Overflow, Wikipedia, MDN, GitHub, Hacker News, News) and fetch_url right alongside workspace coding tools while keeping your chats & files private on your Mac, with a persistent Web On / Offline Only toggle on both Mac and iPhone."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
