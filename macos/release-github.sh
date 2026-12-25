#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-5.0}"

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
    --notes "LambDa ${VERSION}: Inline Picture Drawing & Rich Chat Studio for macOS and iOS! Ask LambDa to draw anything (like a parrot or cartoon dog) and it renders a real picture directly inside the chat bubble via Apple On-Device ImagePlayground, free Gemini/Pollinations AI art, or 100% offline vector SVG->PNG drawing — never dumping Python code. Also renders Mermaid diagrams, native Apple SwiftUI Charts, interactive HTML widgets, inline SVGs, GitHub alert callouts, LaTeX math equations, checklists, and collapsible details directly inside chat."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
