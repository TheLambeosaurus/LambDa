#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-TheLambeosaurus/LambDa}"
VERSION="${2:-3.7.2}"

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
    --notes "Universal macOS 14.0+ build (Apple Silicon & Intel) + matching iPhone & iPad app (ios/) of LambDa ${VERSION}. Deep dogfooding & polish release fixing 18 real visual, stability, and UX bugs across macOS and iOS (MCP stderr 64KB deadlock & env launcher, StatefulTerminal cd-/ANSI/child-process cleanup, git nested untracked diffs, AVAudioEngine zero-channel crash guard, Quiet Canvas model pill dot/chevron & narrow-window auto-collapse, top-aligned code viewer, Mini-IDE unsaved-edit confirmation, smart Cloud Vision fallback, iPhone numbered lists & CDATA RSS stripping)."

echo "Published release ${TAG} at: https://github.com/${REPO}/releases/tag/${TAG}"
