#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-3.4}"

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
    --notes "Universal macOS 14.0+ build (Apple Silicon & Intel) + matching iPhone & iPad app (ios/) of LambDa ${VERSION}. New in 3.4: Quiet Canvas UI Redesign across Mac and iPhone — calm 3-item top bar with privacy dot, spacious open-canvas replies, single + composer menu tucking away secondary tools, auto-appearing right Code & Output drawer, and effortless compact resizing down to 320x380."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
