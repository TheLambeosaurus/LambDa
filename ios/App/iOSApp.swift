import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

@main struct LambDaIOSApp: App {
    @StateObject private var store = LambDaStore()

    var body: some Scene {
        WindowGroup {
            IOSChatRootView(store: store)
                .tint(.teal)
        }
    }
}

struct IOSChatRootView: View {
    @ObservedObject var store: LambDaStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var voice = IOSVoiceController()
    @State private var showHistory = false
    @State private var showCamera = false
    @State private var showDocPicker = false
    @State private var photoPickerItem: PhotosPickerItem? = nil
    @State private var copiedMessageID: UUID? = nil
    @FocusState private var composerFocused: Bool

    private var bodyFontSize: CGFloat { store.settings.textScale.bodySize }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chatScrollView
                composerBar
            }
            .navigationTitle("LambDa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showHistory = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("Chat History")
                }

                ToolbarItem(placement: .principal) {
                    modelSelectorMenu
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        voice.stopSpeaking()
                        voice.stopDictation()
                        store.newChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(store.running)
                    .accessibilityLabel("New Chat")

                    Button {
                        store.showSetup = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings & Models")
                }
            }
            .sheet(isPresented: $showHistory) {
                IOSHistorySheet(store: store)
            }
            .sheet(isPresented: $store.showSetup) {
                IOSSetupView(store: store)
            }
            .sheet(isPresented: $showCamera) {
                IOSCameraPicker { image in
                    store.attachImage(image)
                }
            }
            .fileImporter(isPresented: $showDocPicker, allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .json, .audio], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let first = urls.first {
                    store.attachDocumentURL(first)
                }
            }
            .onAppear {
                LambDaDeepLinkBridge.shared.onPromptReceived = { incoming, autoSend in
                    store.prompt = incoming
                    if autoSend && !store.running {
                        sendOrRegenerate(regenerate: false)
                    }
                }
                LambDaDeepLinkBridge.shared.flushQueued()
            }
            .onOpenURL { url in
                if url.scheme?.lowercased() == "lambda",
                   let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let q = comps.queryItems?.first(where: { $0.name == "q" || $0.name == "prompt" })?.value,
                   !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    LambDaDeepLinkBridge.shared.deliver(prompt: q, autoSend: true)
                }
            }
            .onChange(of: photoPickerItem) {
                guard let item = photoPickerItem else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        store.attachImage(img)
                    }
                    photoPickerItem = nil
                }
            }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    store.refreshAppleOnDevice()
                    store.autoSyncIfConnected()
                }
            }
        }
    }

    private func privacyColor(for tier: IOSPrivacyTier) -> Color {
        switch tier {
        case .privateOnDevice, .privateHomeWiFi: return .green
        case .cloudNoTraining: return .blue
        case .cloudMayLog: return .orange
        }
    }

    private var modelSelectorMenu: some View {
        let activeTier = store.activePrivacyTier
        let tintColor = store.isReady ? privacyColor(for: activeTier) : .teal
        return Menu {
            if !store.privateModels.isEmpty {
                Section("Private · Stays Local") {
                    ForEach(store.privateModels) { model in
                        Button {
                            store.settings.selectedModelID = model.id
                        } label: {
                            HStack {
                                if model.id == store.activeModel?.id {
                                    Image(systemName: "checkmark")
                                }
                                Text("\(model.displayName) · \(model.provider.privacyTier.compactBadge)")
                            }
                        }
                    }
                }
            }
            if !store.cloudModels.isEmpty {
                Section("Free Online · Cloud") {
                    ForEach(store.cloudModels) { model in
                        Button {
                            store.settings.selectedModelID = model.id
                        } label: {
                            HStack {
                                if model.id == store.activeModel?.id {
                                    Image(systemName: "checkmark")
                                }
                                Text("\(model.displayName) · \(model.provider.shortName) [\(model.provider.privacyTier.compactBadge)]")
                            }
                        }
                    }
                }
            }
            Divider()
            Button {
                store.showSetup = true
            } label: {
                Label("Private AI, Free Models & Setup…", systemImage: "lock.shield")
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(tintColor)
                    .frame(width: 8, height: 8)
                Text(store.activeModel?.displayName ?? "Set Up LambDa")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemBackground), in: Capsule())
        }
    }

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if store.currentChat.messages.isEmpty && !store.running {
                        welcomeView
                    }

                    ForEach(Array(store.currentChat.messages.enumerated()), id: \.element.id) { idx, msg in
                        let isLastAssistant = msg.role == "assistant" && idx == store.currentChat.messages.count - 1
                        messageBubble(msg, isLastAssistant: isLastAssistant)
                    }

                    if store.running {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(store.liveStatus.isEmpty ? (store.liveThinking.isEmpty ? "LambDa is thinking…" : "Reasoning…") : store.liveStatus)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if !store.draft.isEmpty {
                                IOSMarkdownView(text: store.draft, fontSize: bodyFontSize)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    }

                    Color.clear.frame(height: 6).id("ios_bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.draft.count / 60) {
                withAnimation { proxy.scrollTo("ios_bottom", anchor: .bottom) }
            }
            .onChange(of: store.currentChat.messages.count) {
                withAnimation { proxy.scrollTo("ios_bottom", anchor: .bottom) }
            }
        }
    }

    private var welcomeView: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 22)
                    .fill(LinearGradient(colors: [Color(red: 0.05, green: 0.14, blue: 0.20), Color(red: 0.02, green: 0.05, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 78, height: 78)
                    .shadow(color: .teal.opacity(0.28), radius: 10, y: 4)
                Text("λ")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color.mint, Color.cyan], startPoint: .top, endPoint: .bottom))
                Image(systemName: "sparkle")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.yellow)
                    .offset(x: 20, y: -18)
            }
            .padding(.top, 20)

            VStack(spacing: 6) {
                Text("Hi, I'm LambDa")
                    .font(.title2.bold())
                Text(
                    store.activeModel?.provider == .appleOnDevice
                        ? "Running 100% privately inside your iPhone — works even without internet."
                        : (store.isReady
                            ? "Ask me anything, snap a photo, or tap the mic to talk."
                            : "Use built-in Apple On-Device AI, Home Mac Wi-Fi, or free online models.")
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            }

            if !store.isReady {
                Button {
                    store.showSetup = true
                } label: {
                    Label("Quick Free Setup (30 sec)", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .padding(.horizontal, 16)
            }

            let starters: [(String, String, String)] = store.settings.appMode == .everyday ? [
                ("Draw a parrot", "paintbrush.pointed.fill", "Draw a colorful parrot sitting on a tropical branch"),
                ("Write a kind message", "envelope.fill", "Help me write a warm, thoughtful message about "),
                ("Dinner from my fridge", "fork.knife", "Suggest an easy, tasty dinner recipe using: "),
                ("Explain simply", "lightbulb.fill", "Explain this clearly in simple everyday terms: ")
            ] : [
                ("Explain code", "chevron.left.forwardslash.chevron.right", "Explain how this code works:\n\n"),
                ("Fix a bug", "ant.fill", "Help me find and fix the bug here:\n\n"),
                ("Write a Swift helper", "swift", "Write a clean Swift helper for "),
                ("Summarize notes", "doc.text.fill", "Summarize these key points clearly:\n\n")
            ]

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(starters, id: \.0) { title, icon, template in
                    Button {
                        store.prompt = template
                        composerFocused = true
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(systemName: icon)
                                .font(.title3)
                                .foregroundStyle(.teal)
                            Text(title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func messageBubble(_ msg: IOSMessage, isLastAssistant: Bool) -> some View {
        if msg.role == "user" {
            HStack {
                Spacer(minLength: 36)
                VStack(alignment: .trailing, spacing: 8) {
                    if let b64 = msg.imageBase64, let data = Data(base64Encoded: b64), let ui = UIImage(data: data) {
                        Image(uiImage: ui)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 180, height: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Text(msg.content)
                        .font(.system(size: bodyFontSize))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.teal, in: RoundedRectangle(cornerRadius: 18))
                        .foregroundStyle(.white)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("λ")
                        .font(.subheadline.bold())
                        .foregroundStyle(.teal)
                    Text(msg.modelLabel ?? "LambDa")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }

                if let think = msg.thinking, !think.isEmpty {
                    DisclosureGroup("Thought process") {
                        Text(think)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.purple)
                }

                if let sources = msg.sources, !sources.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(sources.enumerated()), id: \.element.id) { idx, src in
                                Link(destination: src.url) {
                                    HStack(spacing: 4) {
                                        Text("[\(idx + 1)]").fontWeight(.bold).foregroundStyle(.teal)
                                        Text(src.url.host ?? src.title).lineLimit(1)
                                    }
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color(.tertiarySystemBackground), in: Capsule())
                                }
                            }
                        }
                    }
                }

                if let genB64 = msg.generatedImageBase64, !genB64.isEmpty {
                    IOSGeneratedImageCard(
                        base64: genB64,
                        title: msg.generatedImageTitle ?? "Picture",
                        sourceLabel: msg.generatedImageSource ?? "LambDa"
                    )
                }

                if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    IOSMarkdownView(text: msg.content, fontSize: bodyFontSize)
                }

                // Friendly big-tap action row: Listen, Copy, Share, Regenerate
                HStack(spacing: 16) {
                    Button {
                        voice.toggleReadAloud(messageID: msg.id, text: msg.content)
                    } label: {
                        Label(
                            voice.speakingMessageID == msg.id ? "Stop" : "Listen",
                            systemImage: voice.speakingMessageID == msg.id ? "speaker.slash.fill" : "speaker.wave.2.fill"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(voice.speakingMessageID == msg.id ? .teal : .secondary)

                    Button {
                        UIPasteboard.general.string = msg.content
                        copiedMessageID = msg.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            if copiedMessageID == msg.id { copiedMessageID = nil }
                        }
                    } label: {
                        Label(copiedMessageID == msg.id ? "Copied" : "Copy", systemImage: copiedMessageID == msg.id ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(copiedMessageID == msg.id ? .teal : .secondary)

                    ShareLink(item: msg.content) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.secondary)

                    if isLastAssistant && !store.running {
                        Button {
                            sendOrRegenerate(regenerate: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                        }
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.top, 2)
            }
            .padding(.vertical, 4)
        }
    }

    private var composerBar: some View {
        VStack(spacing: 6) {
            if let model = store.activeModel, model.provider.privacyTier == .cloudMayLog {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.icloud.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("Free cloud (\(model.provider.shortName)) may log chats — avoid private info")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if store.hasPrivateModel && !store.running {
                        Button("Use Private") {
                            store.switchToBestPrivateModel()
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                        .tint(.green)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.09))
            }

            if !store.errorMessage.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(store.errorMessage).font(.caption).foregroundStyle(.orange).lineLimit(3)
                    Spacer()
                    if !store.running, let fallback = store.nextFallbackModel() {
                        Button("Retry on \(fallback.displayName.prefix(16))") {
                            store.retryOnFallbackModel(fallback) { reply in
                                if store.settings.autoReadAloud {
                                    voice.toggleReadAloud(messageID: reply.id, text: reply.content)
                                }
                            }
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Button { store.errorMessage = "" } label: { Image(systemName: "xmark") }.font(.caption2)
                }
                .padding(.horizontal, 14)
            }

            if !voice.voiceError.isEmpty {
                Text(voice.voiceError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
            }

            if store.transcribingAudio {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Transcribing voice memo privately on iPhone…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
            }

            if voice.isLiveVoiceActive {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.circle.fill").foregroundStyle(.teal)
                    Text("Live Voice · \(voice.liveVoicePhase)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("End") { voice.stopLiveVoice() }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.mini)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.teal.opacity(0.10))
            }

            if let docs = store.currentChat.ragDocuments, !docs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(docs) { doc in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text.magnifyingglass").font(.caption2).foregroundStyle(.teal)
                                Text("\(doc.name) (\(doc.pageCount)p)").font(.caption2.weight(.medium))
                                Button { store.removeRAGDocument(id: doc.id) } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }

            if let img = store.attachedImage {
                HStack {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("Photo attached")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button { store.attachedImage = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            showCamera = true
                        } label: {
                            Label("Take Photo", systemImage: "camera")
                        }
                    }
                    PhotosPicker(selection: $photoPickerItem, matching: .images) {
                        Label("Choose from Photos", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showDocPicker = true
                    } label: {
                        Label("Attach PDF, CSV or Voice Memo", systemImage: "doc.text.magnifyingglass")
                    }
                    Divider()
                    Button {
                        store.settings.allowWebSearch.toggle()
                    } label: {
                        Label(
                            store.settings.allowWebSearch ? "Web Search: On" : "Web Search: Off (Offline Only)",
                            systemImage: store.settings.allowWebSearch ? "checkmark.circle.fill" : "globe"
                        )
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.teal)
                }
                .disabled(store.running)

                TextField("Ask LambDa…", text: $store.prompt, axis: .vertical)
                    .focused($composerFocused)
                    .lineLimit(1...5)
                    .font(.system(size: bodyFontSize))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
                    .disabled(store.running)

                Button {
                    voice.toggleLiveVoice { spoken in
                        store.prompt = spoken
                        store.send { reply in
                            voice.speakLiveReply(reply)
                        }
                    }
                } label: {
                    Image(systemName: voice.isLiveVoiceActive ? "waveform.circle.fill" : "waveform.circle")
                        .font(.system(size: 26))
                        .foregroundStyle(voice.isLiveVoiceActive ? .teal : .secondary)
                }
                .accessibilityLabel("Hands-Free Voice Chat")

                Button {
                    voice.stopLiveVoice()
                    voice.toggleDictation(currentText: store.prompt) { updated in
                        store.prompt = updated
                    }
                } label: {
                    Image(systemName: voice.isListening ? "mic.circle.fill" : "mic.circle")
                        .font(.system(size: 28))
                        .foregroundStyle(voice.isListening ? .red : .secondary)
                }
                .disabled(store.running)

                if store.running {
                    Button {
                        store.stop()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.red)
                    }
                } else {
                    Button {
                        voice.stopDictation()
                        composerFocused = false
                        sendOrRegenerate(regenerate: false)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(
                                (store.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.attachedImage == nil)
                                    ? Color.secondary.opacity(0.4) : Color.teal
                            )
                    }
                    .disabled(store.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.attachedImage == nil)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func sendOrRegenerate(regenerate: Bool) {
        let onDone: (IOSMessage) -> Void = { reply in
            if store.settings.autoReadAloud {
                voice.toggleReadAloud(messageID: reply.id, text: reply.content)
            }
        }
        if regenerate {
            store.regenerateLast(onComplete: onDone)
        } else {
            store.send(onComplete: onDone)
        }
    }
}

struct IOSHistorySheet: View {
    @ObservedObject var store: LambDaStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(filteredChats) { chat in
                    Button {
                        store.currentChatID = chat.id
                        dismiss()
                    } label: {
                        HStack {
                            if chat.isPinned {
                                Image(systemName: "pin.fill").foregroundStyle(.teal).font(.caption)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(chat.title)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(chat.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if chat.id == store.currentChatID {
                                Image(systemName: "checkmark").foregroundStyle(.teal)
                            }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            store.togglePin(id: chat.id)
                        } label: {
                            Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
                        }
                        .tint(.teal)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.deleteChat(id: chat.id)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .searchable(text: $store.searchQuery, prompt: "Search chats")
            .navigationTitle("Your Chats")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("New Chat") {
                        store.newChat()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var filteredChats: [IOSChat] {
        let sorted = store.chats.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.updatedAt > b.updatedAt
        }
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return sorted }
        return sorted.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.messages.contains { $0.content.localizedCaseInsensitiveContains(q) }
        }
    }
}

struct IOSCameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: IOSCameraPicker
        init(_ parent: IOSCameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
