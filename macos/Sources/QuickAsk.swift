import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Global ⌥Space Hotkey Coordinator (Carbon HIToolbox — zero Accessibility prompt needed!)

@MainActor final class GlobalHotkeyController {
    static let shared = GlobalHotkeyController()
    private var hotKeyRef: EventHotKeyRef? = nil
    private var handlerRef: EventHandlerRef? = nil
    private var panel: NSPanel? = nil

    func install(desk: Desk) {
        guard hotKeyRef == nil else { return }

        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ -> OSStatus in
                Task { @MainActor in
                    GlobalHotkeyController.shared.toggleFloatingPanel()
                }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &handlerRef
        )
        guard status == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4C4D4441), id: 1) // 'LMDA'
        // Option + Space (kVK_Space = 49, optionKey = 2048)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        _ = desk
    }

    func toggleFloatingPanel() {
        if let existing = panel, existing.isVisible {
            existing.orderOut(nil)
            return
        }
        showFloatingPanel()
    }

    func showFloatingPanel() {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: QuickAskView(desk: Desk.shared, onDismiss: { [weak p] in
                p?.orderOut(nil)
            }))
            p.center()
            panel = p
        }
        panel?.center()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Menu Bar & Floating Quick-Ask UI

struct QuickAskView: View {
    @ObservedObject var desk: Desk
    var onDismiss: (() -> Void)? = nil
    @Environment(\.openWindow) private var openWindow

    @State private var query = ""
    @State private var answer = ""
    @State private var thinking = ""
    @State private var lastPrompt = ""
    @State private var running = false
    @State private var errorText = ""
    @State private var runTask: Task<Void, Never>? = nil
    @State private var copied = false
    @StateObject private var voice = VoiceInputController()
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: desk.activePrivacyTier.systemIcon)
                    .foregroundStyle(desk.activePrivacyTier == .privateOnDevice ? Color.green : (desk.activePrivacyTier == .cloudMayLog ? Color.orange : Color.blue))
                Text("LambDa Quick-Ask")
                    .font(.system(size: 13, weight: .semibold))
                Text(desk.activePrivacyTier.compactBadge)
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((desk.activePrivacyTier == .privateOnDevice ? Color.green : (desk.activePrivacyTier == .cloudMayLog ? Color.orange : Color.blue)).opacity(0.14), in: Capsule())
                    .foregroundStyle(desk.activePrivacyTier == .privateOnDevice ? Color.green : (desk.activePrivacyTier == .cloudMayLog ? Color.orange : Color.blue))
                Spacer()

                Menu {
                    if desk.appleOnDeviceAvailability.isAvailable || !desk.installedModels.isEmpty {
                        Section("Private · On-Device") {
                            if desk.appleOnDeviceAvailability.isAvailable {
                                Button("Apple On-Device · Built-In") { desk.selectedModel = AppleOnDeviceEngine.modelID }
                            }
                            ForEach(desk.installedModels) { m in
                                Button(m.displayName) { desk.selectedModel = m.name }
                            }
                        }
                    }
                    if !desk.configuredCloudModels.isEmpty {
                        Section("Free Online · Cloud") {
                            ForEach(desk.configuredCloudModels) { m in
                                Button("\(m.displayName) · \(m.provider.shortName) [\(m.provider.privacyTier.compactBadge)]") { desk.selectedModel = m.id }
                            }
                        }
                    }
                } label: {
                    Text(desk.activeModelDisplayName)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Text("⌥Space")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.03))

            Divider()

            // Quick input bar
            HStack(spacing: 8) {
                TextField("Ask a quick coding question or paste an error…", text: $query, axis: .vertical)
                    .focused($inputFocused)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .lineLimit(1...5)
                    .disabled(running)
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.isEmpty || press.modifiers.contains(.command) {
                            askQuick()
                            return .handled
                        }
                        return .ignored
                    }

                Button {
                    voice.toggle(currentText: query) { updated in
                        query = updated
                    }
                } label: {
                    Image(systemName: voice.isListening ? "mic.fill" : "mic")
                        .foregroundStyle(voice.isListening ? .red : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(running)
                .help(voice.isListening ? "Stop on-device dictation" : "Dictate offline with your voice")

                Button {
                    if let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty {
                        query = query.isEmpty ? "Explain or fix this:\n\n\(clip.prefix(3000))" : query + "\n\n" + String(clip.prefix(3000))
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Paste clipboard text")

                if running {
                    Button {
                        runTask?.cancel()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        askQuick()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title3)
                            .foregroundStyle(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary.opacity(0.4) : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(11)

            if !errorText.isEmpty {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            // Streaming answer area
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if answer.isEmpty && !running {
                        VStack(spacing: 6) {
                            Text("Ready locally & free online")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("Press Return to ask · Promote any reply into the full 3-pane workstation.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else {
                        if running && answer.isEmpty {
                            HStack(spacing: 8) {
                                CalmSpinner(size: 13)
                                Text(thinking.isEmpty ? "Thinking…" : "Reasoning…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if !answer.isEmpty {
                            MarkdownView(text: answer)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 200, maxHeight: 340)

            Divider()

            // Footer actions
            HStack(spacing: 8) {
                Button {
                    openMainWindow()
                    onDismiss?()
                } label: {
                    Label("Open App", systemImage: "macwindow")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    onDismiss?()
                    openMainWindow()
                    desk.captureScreenSnipToChat()
                } label: {
                    Label("Snip", systemImage: "camera.viewfinder")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Capture screen region into LambDa chat (⌘⇧L)")

                if desk.ollamaOnline {
                    Button {
                        desk.unloadRunningLocalModels()
                    } label: {
                        Label("Free RAM", systemImage: "memorychip")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Unload running Ollama models from unified memory")
                }

                Spacer()

                if !answer.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(answer, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        desk.promoteQuickAsk(
                            prompt: lastPrompt,
                            answer: answer,
                            thinking: thinking,
                            modelName: desk.activeModelDisplayName
                        )
                        openMainWindow()
                        onDismiss?()
                    } label: {
                        Label("Continue in Chat →", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.025))
        }
        .frame(width: 480)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { inputFocused = true }
    }

    private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let mainWin = NSApp.windows.first(where: { ($0.title == "LambDa" || $0.identifier?.rawValue.contains("main") == true) && $0.isVisible }) {
            mainWin.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }

    private func askQuick() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !running else { return }
        lastPrompt = q
        query = ""
        answer = ""
        thinking = ""
        errorText = ""
        running = true

        let modelTag = desk.settings.selectedModel
        let useAppleOnDevice = desk.isUsingAppleOnDevice
        let cloudSel = desk.activeCloudSelection
        let apiKey = cloudSel.flatMap { desk.providerKeys[$0.provider] } ?? ""
        let baseURL = desk.settings.ollamaBaseURL
        let caps = desk.activeModelCapabilities
        let msgs: [[String: Any]] = [
            ["role": "system", "content": "You are LambDa Quick-Ask on macOS. Give crisp, direct, accurate technical answers with concise Markdown code blocks."],
            ["role": "user", "content": q]
        ]

        runTask = Task {
            defer { running = false; runTask = nil }
            do {
                if useAppleOnDevice {
                    _ = try await AppleOnDeviceEngine.streamTurn(
                        messages: msgs, maxTokens: 1200, temperature: 0.25,
                        onContent: { self.answer += $0 }
                    )
                } else if let cloudSel {
                    _ = try await CloudClient.streamTurn(
                        provider: cloudSel.provider, modelID: cloudSel.modelID, apiKey: apiKey,
                        messages: msgs, tools: nil, maxTokens: 1800, temperature: 0.25,
                        onThinking: { self.thinking += $0 },
                        onContent: { self.answer += $0 }
                    )
                } else {
                    _ = try await StreamEngine.streamTurn(
                        baseURL: baseURL, model: modelTag, messages: msgs, tools: nil,
                        supportsThinking: caps.contains("thinking"), reason: false,
                        numCtx: 4096, numPredict: 1600, temperature: 0.25,
                        onThinking: { self.thinking += $0 },
                        onContent: { self.answer += $0 }
                    )
                }
            } catch {
                if !Task.isCancelled { errorText = error.localizedDescription }
            }
        }
    }
}
