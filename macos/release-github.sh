#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-3.2}"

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
    --notes "Universal macOS 14.0+ build (Apple Silicon & Intel) + matching iPhone & iPad app (ios/) of LambDa ${VERSION}. New in 3.2: Built-in Apple On-Device FoundationModels (Apple Intelligence) hardware-sandboxed private AI on macOS 26+ and iOS 26+ (zero downloads, zero API keys, zero cloud logging), plus unmistakable Privacy Badges & Guardrails across Mac and iPhone (Green Private On-Device vs Blue Free Cloud No Training vs Amber Free Cloud May Log with 1-click Switch to Private)."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
