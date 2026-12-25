# LambDa λ

*Named in loving memory of Lamb.*

**LambDa** is a fast, native SwiftUI AI companion for **macOS** and **iPhone** supporting **private on-device AI** (**Apple On-Device `FoundationModels` / Apple Intelligence** + local **Ollama** models with optional **agentic live web research** via `web_search` & `fetch_url`) alongside **six official free online model providers** (Google Gemini, OpenRouter Free, Groq, GitHub Models, Cerebras, Mistral Free) with clear **Privacy Badges & Guardrails** (Green `Private · On-Device` vs Blue `Free Cloud · No Training` vs Amber `Free Cloud · May Log`).

Designed to serve both **everyday family use** (calm Everyday Mode, large readable selectable text, built-in **Live Agent Browser** with human-in-the-loop sign-in & sensitive-click approval, photo analysis, on-device voice dictation, one-tap Read Aloud, built-in zero-setup Apple On-Device privacy, optional Web Search) and **full-power software engineering** (Codex/Antigravity-style 3-pane workstation shrinking down to `320×380` with dockable left/right Browser & Output workbench, local models that can search Stack Overflow/MDN/GitHub/Wikipedia/News, drive live websites, AND edit your workspace in the same turn, Repo Map symbol index, editable Mini-IDE, live code runner + Fix Error, multi-file Undo Turn, Stateful Terminal with ANSI colors, Compare Arena, Menu Bar `⌥Space` Quick-Ask, and local `stdio` MCP servers).

## Repository Layout

- [`Shared/LambDaCore/`](Shared/LambDaCore/) — Shared cross-platform Swift Package (macOS & iOS) for streaming `<think>` parsing, token-aware context budgeting & tool-output pruning, strict tool-call JSON validation, agent loop detection, retry backoff policies, inter-token stall watchdogs, and redacted diagnostics (`swift test`).
- [`macos/`](macos/) — Native Universal macOS 14.0+ app (`arm64` + `x86_64`), Apple Keychain storage, off-main-thread backup-protected persistence, per-thread run isolation, Shadow DOM / iframe / vision Live Browser, build/DMG packaging scripts, and automated QA suites.
- [`ios/`](ios/) — Native iOS 17.0+ iPhone & iPad companion app (`LambDa.xcodeproj`) with Apple Keychain storage, automatic retry & stall recovery, built-in Apple On-Device private AI (iOS 26+), native Web Research toggle, Everyday & Code modes, Privacy Badges, Camera & Photo Picker, Voice Dictation, Read Aloud, Free Online AI, and Home Mac Ollama Wi-Fi bridge.

## Install on macOS

1. Download the latest `LambDa-*.dmg` from [GitHub Releases](https://github.com/TheLambeosaurus/LambDa/releases/latest).
2. Drag **LambDa.app** onto **Applications**.
3. On first launch, if macOS shows an unidentified-developer notice, open **System Settings → Privacy & Security → Open Anyway** (or run `xattr -cr "/Applications/LambDa.app"`).
4. Press **`⌘M`** inside LambDa to use **Apple On-Device** (macOS 26+ Apple Silicon), click **1-Click Install Ollama** for offline local models, or connect a free online provider.

## Build from Source

### macOS
```bash
cd macos
./package-dmg.sh
```
Outputs `Dist/LambDa-6.0.dmg`, `Dist/LambDa-6.0.zip`, and installs `~/Applications/LambDa.app`.

To sign and notarize with an Apple Developer ID certificate for zero Gatekeeper warnings when sharing with friends:
```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE="lambda-notary" ./package-dmg.sh
```

### iPhone / iPad
Open `ios/LambDa.xcodeproj` in Xcode (see [`ios/Install on iPhone.md`](ios/Install%20on%20iPhone.md)).
