# Installing LambDa 7.0 on iPhone & iPad (Family & TestFlight Guide)

LambDa for iPhone includes **Apple On-Device Private AI**, **Home Mac Wi-Fi Auto-Discovery (Bonjour)**, **Free Online Cloud AI**, **Picture Studio + Charts + Mermaid**, **Voice Chat & Audio Memo Transcription**, **Siri & Action Button Shortcuts**, **Private iCloud Drive Sync**, and **Share → LambDa** from Safari, Notes, and Files!

---

## Option 1: 1-Command Direct Install (USB or Paired Wi-Fi — 1 Minute)

On your Mac, open Terminal in `LambDa/ios` and check paired devices:
```bash
cd /Users/trentonrobison/Documents/LambDa/ios
./install-iphone.sh
```

Install directly onto a paired iPhone (unlock the iPhone first):
```bash
./install-iphone.sh "trenton’s iPhone"
# or
./install-iphone.sh "Kate’s iPhone"
```

*Or open `LambDa.xcodeproj` in Xcode, pick the iPhone at the top bar, and press **Run (`⌘R`)**.*
- **First-time developer trust on iPhone**: **Settings → General → VPN & Device Management → Trust** your developer profile.

---

## Option 2: TestFlight for Wife & Parents (Recommended — 90-Day Auto-Updates, Zero Cables!)

If you have an active Apple Developer Program membership (`Team 6Q92BDDXU3`), TestFlight lets your wife and her parents install LambDa with 1 tap and never plug their iPhone into a Mac again:

1. Run our 1-command TestFlight archiver:
   ```bash
   cd /Users/trentonrobison/Documents/LambDa/ios
   ./install-iphone.sh --archive
   ```
2. Xcode Organizer opens automatically → click **Distribute App** → **TestFlight & App Store** → **Upload**.
3. In [App Store Connect](https://appstoreconnect.apple.com) → **LambDa** → **TestFlight** → add your wife and her parents under **Internal / Family Testers**.
4. They install Apple's free **TestFlight** app once and tap **Install LambDa**. Every future update pushes straight to their iPhones!

---

## First-Time Setup Inside LambDa on iPhone (30 Seconds)

Open **LambDa** on iPhone → tap the **gear icon** (⚙️):

1. **Built-In Private AI (Apple On-Device)** *(iPhone 15 Pro / 16 / 17 on iOS 26+ with Apple Intelligence)*:
   - Works immediately with **zero accounts, zero API keys, and zero cloud logging** — even in Airplane Mode!
2. **Home Mac Offline Bridge (1-Tap Auto-Discover)**:
   - On your Mac, turn on **Settings → General → Advertise local Ollama on Home Wi-Fi**.
   - On iPhone, tap **Discover Home Mac** to connect to your Mac's local Gemma 4 / Qwen models over Wi-Fi in 1 tap!
3. **Free Online AI (Works Anywhere on Cellular)**:
   - Paste a free **Google Gemini**, **OpenRouter Free**, **Groq**, or **Cerebras** key. Clear Privacy Badges show green `Private` vs blue `No Training` vs amber `May Log`.
4. **Private iCloud Drive Sync (Mac ↔ iPhone)**:
   - Tap **Connect iCloud Drive Folder** once to automatically sync threads, memories, and routines between Mac and iPhone!
5. **Family Comfort Settings**:
   - Under **Comfort & Display**, choose **Standard / Large / Extra Large** text size.
   - Use **Share → LambDa** from Safari, Notes, or Files, or assign **Ask LambDa** to the iPhone Action Button or Siri!
