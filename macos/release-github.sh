#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-3.1}"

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
    --notes "Universal macOS 14.0+ build (Apple Silicon & Intel) of LambDa ${VERSION} — Everyday & Pro Coding AI workstation with responsive 3-pane UI, Everyday Mode + Read Aloud for family, Stateful Terminal, Repo Map, Editable Mini-IDE, Voice Dictation, Free Online & Offline Ollama models, Compare Arena, MCP tools, and matching iPhone app source in ios/."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
