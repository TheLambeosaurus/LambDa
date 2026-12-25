# LambDa λ

*Named in loving memory of Lamb.*

**LambDa 7.0** is a fast, native SwiftUI AI companion for **macOS** and **iPhone** supporting **private on-device AI** (**Apple On-Device `FoundationModels` / Apple Intelligence** + local **Ollama** models with optional **agentic live web research** via `web_search` & `fetch_url`) alongside **six official free online model providers** (Google Gemini, OpenRouter Free, Groq, GitHub Models, Cerebras, Mistral Free) with clear **Privacy Badges & Guardrails** (Green `Private · On-Device` vs Blue `Free Cloud · No Training` vs Amber `Free Cloud · May Log`).

Designed for both **everyday family use** (calm Everyday Mode with 20-second onboarding wizard, large readable selectable text, **Picture Studio** inline drawing & charts, **Writing Canvas** with selection-only Accept/Reject diffs + Apple Mail & PDF export, **Multi-Tab Live Agent Browser** with human-in-the-loop sign-in & sensitive-click approval, **Apple Calendar & Reminders** tools, hands-free Live Voice Chat, on-device audio memo transcription, Hybrid Semantic + BM25 PDF/DOCX/CSV Q&A, macOS **Services → Ask LambDa**, and iOS **Share → LambDa**) and **full-power software engineering** (Codex-style 3-pane workstation shrinking down to `320×380`, **Parallel Sub-Agents** via `/parallel` & `delegate_subtasks`, real local **Model Speed Benchmarks** feeding speed-weighted Smart Auto routing, **Auto-Free Idle RAM** timer, isolated Git Worktrees, hunk-by-hunk diffs, `gh` PR/CI diagnosis, Repo Map, editable Mini-IDE, Stateful Terminal, `⌘K` Command Palette, Menu Bar `⌥Space` Quick-Ask + Screen Snip, and local `stdio` MCP servers).

## Repository Layout

- [`Shared/LambDaCore/`](Shared/LambDaCore/) — Shared cross-platform Swift Package (macOS & iOS) for Hybrid Semantic (`NaturalLanguage`) + BM25 RAG, speed-weighted Smart Auto routing, benchmark & sub-agent records, `lambda://` deep-link parsing, diff hunk parsing, conflict-free iCloud sync merging, cyclic-safe Mermaid & chart specs, `<think>` parsing, tool validation, loop detection, and redacted diagnostics (`swift test`).
- [`macos/`](macos/) — Native Universal macOS 14.0+ app (`arm64` + `x86_64`), macOS Services (`Ask LambDa`) & `lambda://` URL scheme, Parallel Sub-Agents, real local Model Benchmarks, Auto-Idle RAM reclaim, Apple Keychain storage, off-main-thread backup-protected persistence, Live Browser, notarization helper (`notarize-setup.sh`), and automated QA suites.
- [`ios/`](ios/) — Native iOS 17.0+ iPhone & iPad companion app (`LambDa.xcodeproj`) + embedded **`LambDaShareExtension`** (`Share → LambDa`), Siri & Action Button `AppIntents`, built-in Apple On-Device private AI (iOS 26+), Bonjour Home Mac Wi-Fi auto-discovery, persistent iCloud Drive auto-sync, Picture Studio + Charts + Mermaid, Voice Chat, Camera, and 1-command direct/TestFlight installer (`install-iphone.sh`).

## Install on macOS

1. Download the latest `LambDa-*.dmg` from [GitHub Releases](https://github.com/TheLambeosaurus/LambDa/releases/latest).
2. Drag **LambDa.app** onto **Applications**.
3. On first launch, if macOS shows an unidentified-developer notice, open **System Settings → Privacy & Security → Open Anyway** (or run `xattr -cr "/Applications/LambDa.app"`).
4. Follow the 20-second Welcome Wizard (or press **`⌘M`**) to use **Apple On-Device**, **1-Click Install Ollama**, or a **Free Online** provider.

## Build from Source

### macOS
```bash
cd macos
./package-dmg.sh
```
Outputs `Dist/LambDa-7.0.dmg`, `Dist/LambDa-7.0.zip`, and installs `~/Applications/LambDa.app`.

For zero-warning Developer ID notarization when sharing with friends & family:
```bash
cd macos
./notarize-setup.sh
```

### iPhone / iPad
Use the 1-command installer or open `ios/LambDa.xcodeproj` in Xcode (see [`ios/Install on iPhone.md`](ios/Install%20on%20iPhone.md)):
```bash
cd ios
./install-iphone.sh              # Lists paired iPhones
./install-iphone.sh --archive    # Builds TestFlight .xcarchive & opens Organizer
```
