import SwiftUI
import UIKit
import AudioToolbox

// MARK: - Unified iOS Store (Uses shared ThinkTagSplitter, StreamRetryPolicy & StreamStallWatchdog from Shared/LambDaCore)

@MainActor final class LambDaStore: ObservableObject {
    @Published var chats: [IOSChat] = []
    @Published var currentChatID: UUID? = nil
    @Published var settings = IOSSettings() { didSet { saveSettings() } }
    @Published var keys: [IOSProviderID: String] = [:]
    @Published var catalogByProvider: [IOSProviderID: [IOSModelOption]] = [:]
    @Published var homeMacModels: [IOSModelOption] = []
    @Published var homeMacOnline = false
    @Published var appleOnDeviceAvailability: IOSAppleOnDeviceAvailability = IOSAppleOnDeviceEngine.checkAvailability()

    @Published var prompt = ""
    @Published var attachedImage: UIImage? = nil
    @Published var draft = ""
    @Published var liveThinking = ""
    @Published var liveStatus = ""
    @Published var running = false
    @Published var errorMessage = ""
    @Published var testingProvider: IOSProviderID? = nil
    @Published var providerError: [IOSProviderID: String] = [:]
    @Published var showSetup = false
    @Published var searchQuery = ""
    @Published var memories: [MemoryItem] = []
    @Published var syncStatus = ""
    @Published var autoSyncConnected = IOSSyncBridge.hasSavedSyncBookmark
    @Published var transcribingAudio = false

    private var activeTask: Task<Void, Never>? = nil

    var currentIndex: Int {
        chats.firstIndex(where: { $0.id == currentChatID }) ?? 0
    }

    var currentChat: IOSChat {
        guard !chats.isEmpty else { return IOSChat() }
        return chats[currentIndex]
    }

    var availableModels: [IOSModelOption] {
        var list: [IOSModelOption] = []
        if appleOnDeviceAvailability.isAvailable {
            list.append(.appleOnDevice)
        }
        list.append(contentsOf: homeMacModels)
        for p in IOSProviderID.allCases where p.isCloud {
            if let k = keys[p], !k.isEmpty {
                list.append(contentsOf: catalogByProvider[p] ?? p.defaultModels)
            }
        }
        return list
    }

    var privateModels: [IOSModelOption] {
        availableModels.filter { $0.provider.privacyTier.isPrivate }
    }

    var cloudModels: [IOSModelOption] {
        availableModels.filter { $0.provider.isCloud }
    }

    var hasPrivateModel: Bool { !privateModels.isEmpty }

    var activeModel: IOSModelOption? {
        availableModels.first { $0.id == settings.selectedModelID } ?? availableModels.first
    }

    var activePrivacyTier: IOSPrivacyTier {
        activeModel?.provider.privacyTier ?? (appleOnDeviceAvailability.isAvailable ? .privateOnDevice : .cloudMayLog)
    }

    var isReady: Bool { !availableModels.isEmpty }

    func refreshAppleOnDevice() {
        appleOnDeviceAvailability = IOSAppleOnDeviceEngine.checkAvailability()
        if activeModel == nil && appleOnDeviceAvailability.isAvailable {
            settings.selectedModelID = IOSModelOption.appleOnDevice.id
        }
    }

    func switchToBestPrivateModel() {
        if appleOnDeviceAvailability.isAvailable {
            settings.selectedModelID = IOSModelOption.appleOnDevice.id
        } else if let mac = homeMacModels.first {
            settings.selectedModelID = mac.id
        } else {
            showSetup = true
        }
    }

    init() {
        for p in IOSProviderID.allCases where p.isCloud {
            catalogByProvider[p] = p.defaultModels
        }
        if let data = try? Data(contentsOf: IOSStorage.settingsURL),
           let dec = try? JSONDecoder().decode(IOSSettings.self, from: data) {
            settings = dec
        }
        chats = IOSStorage.loadChatsWithBackupRecovery()
        currentChatID = chats[0].id
        keys = IOSStorage.loadKeys()
        memories = IOSStorage.loadMemories()
        appleOnDeviceAvailability = IOSAppleOnDeviceEngine.checkAvailability()
        if availableModels.first(where: { $0.id == settings.selectedModelID }) == nil,
           let first = availableModels.first {
            settings.selectedModelID = first.id
        }

        Task {
            await refreshOpenRouterFreeModels()
            if !settings.homeMacOllamaURL.isEmpty {
                await refreshHomeMacModels()
            }
            autoSyncIfConnected()
        }
    }

    func saveChats() {
        IOSStorage.saveChats(chats)
    }

    func attachImage(_ image: UIImage) {
        attachedImage = image
        // Auto-switch to a vision-capable model if active model is text-only (e.g. Apple On-Device)
        if let cur = activeModel, !cur.supportsVision {
            if let vision = privateModels.first(where: \.supportsVision) ?? cloudModels.first(where: \.supportsVision) {
                settings.selectedModelID = vision.id
            } else {
                errorMessage = "Active model handles text only — connect Gemini or a Vision model on your Home Mac to ask about photos."
            }
        }
    }

    private func normalizedHomeMacURL(_ raw: String) -> String {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !clean.isEmpty && !clean.contains("://") {
            clean = "http://" + clean
        }
        return clean
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            try? data.write(to: IOSStorage.settingsURL, options: .atomic)
        }
    }

    func newChat() {
        guard !running else { return }
        if !chats[0].messages.isEmpty {
            chats.insert(IOSChat(), at: 0)
        }
        currentChatID = chats[0].id
        prompt = ""
        attachedImage = nil
        errorMessage = ""
    }

    func deleteChat(id: UUID) {
        guard !running else { return }
        chats.removeAll { $0.id == id }
        if chats.isEmpty { chats = [IOSChat()] }
        if currentChatID == id { currentChatID = chats[0].id }
        saveChats()
    }

    func togglePin(id: UUID) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[i].isPinned.toggle()
        saveChats()
    }

    func addMemory(_ text: String, category: MemoryCategory = .preference) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        memories.insert(MemoryItem(text: clean, category: category), at: 0)
        IOSStorage.saveMemories(memories)
    }

    func deleteMemory(id: UUID) {
        memories.removeAll { $0.id == id }
        IOSStorage.saveMemories(memories)
    }

    func attachDocumentURL(_ url: URL) {
        if IOSAudioTranscriber.isAudioFile(url) {
            guard !transcribingAudio else { return }
            transcribingAudio = true
            errorMessage = ""
            let name = url.lastPathComponent
            Task {
                defer { transcribingAudio = false }
                let res = await IOSAudioTranscriber.transcribe(url: url)
                switch res {
                case .success(let transcript):
                    let indexed = DocumentRAG.indexPlainText(transcript, sourceName: "\(name) (Transcript).txt")
                    var docs = chats[currentIndex].ragDocuments ?? []
                    docs.removeAll { $0.name == indexed.name }
                    docs.append(indexed)
                    chats[currentIndex].ragDocuments = docs
                    saveChats()
                    if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        prompt = "Summarize this voice recording with key takeaways and a short checklist."
                    }
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
            return
        }
        if let indexed = IOSDocumentImporter.importDocument(from: url) {
            var docs = chats[currentIndex].ragDocuments ?? []
            docs.removeAll { $0.name == indexed.name }
            docs.append(indexed)
            chats[currentIndex].ragDocuments = docs
            saveChats()
        } else {
            errorMessage = "Could not read text from \(url.lastPathComponent)."
        }
    }

    func removeRAGDocument(id: UUID) {
        chats[currentIndex].ragDocuments?.removeAll { $0.id == id }
        saveChats()
    }

    func syncWithMacFile(_ url: URL, persistBookmark: Bool = true) {
        if persistBookmark {
            IOSSyncBridge.saveSyncBookmark(for: url)
            autoSyncConnected = IOSSyncBridge.hasSavedSyncBookmark
        }
        do {
            let merged = try IOSSyncBridge.syncWithFileURL(url, localChats: chats, localMemories: memories)
            chats = merged.chats
            memories = merged.memories
            if currentChatID == nil || !chats.contains(where: { $0.id == currentChatID }) {
                currentChatID = chats.first?.id
            }
            saveChats()
            IOSStorage.saveMemories(memories)
            let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
            syncStatus = merged.importedCount > 0 ? "Auto-synced \(merged.importedCount) update(s) · \(stamp)" : "Synced · \(stamp)"
        } catch {
            syncStatus = "Sync failed: \(error.localizedDescription)"
        }
    }

    func autoSyncIfConnected() {
        guard let url = IOSSyncBridge.resolveSavedSyncURL() else { return }
        syncWithMacFile(url, persistBookmark: false)
    }

    func disconnectAutoSync() {
        IOSSyncBridge.clearSyncBookmark()
        autoSyncConnected = false
        syncStatus = "Auto-sync disconnected."
    }

    // MARK: - Provider & Home Mac Discovery

    func refreshOpenRouterFreeModels() async {
        guard let url = URL(string: "https://openrouter.ai/api/v1/models") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("LambDa-iOS/3.1", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = obj["data"] as? [[String: Any]] else { return }

        var found: [IOSModelOption] = []
        for e in entries {
            guard let id = e["id"] as? String, !id.hasPrefix("~"), !id.lowercased().contains("lyria") else { continue }
            let p = e["pricing"] as? [String: Any] ?? [:]
            guard "\(p["prompt"] ?? "")" == "0" && "\(p["completion"] ?? "")" == "0" else { continue }
            let rawName = (e["name"] as? String) ?? id
            let clean = rawName.replacingOccurrences(of: " (free)", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
            let arch = e["architecture"] as? [String: Any] ?? [:]
            let mods = Set((arch["input_modalities"] as? [String]) ?? [])
            found.append(IOSModelOption(
                provider: .openrouter,
                modelID: id,
                displayName: clean + " (Free)",
                supportsVision: mods.contains("image") || id.lowercased().contains("-vl"),
                supportsThinking: id.lowercased().contains("r1") || id.lowercased().contains("gemma-4") || id.lowercased().contains("think")
            ))
        }
        if !found.isEmpty {
            catalogByProvider[.openrouter] = Array(found.prefix(12))
        }
    }

    func saveAndTestCloudKey(_ provider: IOSProviderID, key: String) async {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            providerError[provider] = "Paste a free API key first."
            return
        }
        testingProvider = provider
        providerError[provider] = nil
        defer { testingProvider = nil }

        do {
            try await validateCloudKey(provider: provider, key: clean)
            keys[provider] = clean
            IOSStorage.saveKeys(keys)
            if provider == .openrouter { await refreshOpenRouterFreeModels() }
            if let first = (catalogByProvider[provider] ?? provider.defaultModels).first {
                settings.selectedModelID = first.id
            }
        } catch {
            providerError[provider] = error.localizedDescription
        }
    }

    func removeCloudKey(_ provider: IOSProviderID) {
        keys[provider] = nil
        providerError[provider] = nil
        IOSStorage.saveKeys(keys)
        if let first = availableModels.first {
            settings.selectedModelID = first.id
        }
    }

    private func validateCloudKey(provider: IOSProviderID, key: String) async throws {
        var req: URLRequest
        switch provider {
        case .gemini:
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models")!
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            req = URLRequest(url: comps.url!, timeoutInterval: 10)
        case .openrouter:
            req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/key")!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .groq:
            req = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/models")!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .github:
            req = URLRequest(url: URL(string: "https://models.github.ai/catalog/models")!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .cerebras:
            req = URLRequest(url: URL(string: "https://api.cerebras.ai/v1/models")!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .mistral:
            req = URLRequest(url: URL(string: "https://api.mistral.ai/v1/models")!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .appleOnDevice, .ollama:
            return
        }
        let (_, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw LambDaIssue.message("\(provider.shortName) didn't accept that key (HTTP \(http.statusCode)). Double-check and try again.")
        }
    }

    func refreshHomeMacModels() async {
        let base = normalizedHomeMacURL(settings.homeMacOllamaURL)
        if base != settings.homeMacOllamaURL {
            settings.homeMacOllamaURL = base
        }
        guard !base.isEmpty, let url = URL(string: base + "/api/tags") else {
            homeMacModels = []
            homeMacOnline = false
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = "GET"
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = obj["models"] as? [[String: Any]] else {
                homeMacOnline = false
                homeMacModels = []
                return
            }
            homeMacModels = arr.compactMap { entry in
                guard let name = entry["name"] as? String else { return nil }
                let caps = Set((entry["capabilities"] as? [String]) ?? [])
                return IOSModelOption(
                    provider: .ollama,
                    modelID: name,
                    displayName: name,
                    supportsVision: caps.contains("vision") || name.lowercased().contains("gemma4") || name.lowercased().contains("qwen3.5"),
                    supportsThinking: caps.contains("thinking") || name.lowercased().contains("qwen3") || name.lowercased().contains("r1")
                )
            }
            homeMacOnline = true
            if activeModel == nil, let first = homeMacModels.first {
                settings.selectedModelID = first.id
            }
        } catch {
            homeMacOnline = false
            homeMacModels = []
        }
    }

    // MARK: - Send, Stream & Regenerate

    func nextFallbackModel() -> IOSModelOption? {
        let curID = activeModel?.id
        return availableModels.first { $0.id != curID }
    }

    func retryOnFallbackModel(_ model: IOSModelOption, onComplete: ((IOSMessage) -> Void)? = nil) {
        guard !running else { return }
        settings.selectedModelID = model.id
        errorMessage = ""
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachedImage != nil {
            send(onComplete: onComplete)
        } else {
            regenerateLast(onComplete: onComplete)
        }
    }

    func stop() {
        activeTask?.cancel()
    }

    func regenerateLast(onComplete: ((IOSMessage) -> Void)? = nil) {
        guard !running else { return }
        var c = chats[currentIndex]
        if c.messages.last?.role == "assistant" { c.messages.removeLast() }
        guard let lastUser = c.messages.last, lastUser.role == "user" else { return }
        c.messages.removeLast()
        chats[currentIndex] = c
        prompt = lastUser.content
        if let b64 = lastUser.imageBase64, let d = Data(base64Encoded: b64) {
            attachedImage = UIImage(data: d)
        }
        send(onComplete: onComplete)
    }

    func send(onComplete: ((IOSMessage) -> Void)? = nil) {
        let q = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !running, (!q.isEmpty || attachedImage != nil) else { return }
        guard let model = activeModel else {
            showSetup = true
            return
        }

        let imageBase64 = attachedImage.flatMap { encodeJPEG($0) }
        let finalText = q.isEmpty ? "What is in this photo?" : q

        var chat = chats.remove(at: currentIndex)
        chat.messages.append(IOSMessage(role: "user", content: finalText, imageBase64: imageBase64))
        chat.updatedAt = Date()
        chats.insert(chat, at: 0)
        currentChatID = chat.id

        prompt = ""
        attachedImage = nil
        draft = ""
        liveThinking = ""
        liveStatus = ""
        errorMessage = ""
        running = true
        saveChats()

        let history = chat.messages
        let targetChatID = chat.id
        let mode = settings.appMode
        let apiKey = keys[model.provider] ?? ""
        let geminiKey = keys[.gemini]
        let ollamaURL = normalizedHomeMacURL(settings.homeMacOllamaURL)
        let webEnabled = settings.allowWebSearch
        let chatRAGDocs = chat.ragDocuments ?? []

        activeTask = Task {
            var usedSources: [IOSWebSource] = []
            var genImageB64: String? = nil
            var genImageTitle: String? = nil
            var genImageSource: String? = nil

            defer {
                let finalContent = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalThink = liveThinking.trimmingCharacters(in: .whitespacesAndNewlines)
                if let targetIdx = chats.firstIndex(where: { $0.id == targetChatID }) {
                    if !finalContent.isEmpty || genImageB64 != nil {
                        let reply = IOSMessage(
                            role: "assistant",
                            content: finalContent + (Task.isCancelled ? "\n\n[Stopped]" : ""),
                            thinking: finalThink.isEmpty ? nil : finalThink,
                            generatedImageBase64: genImageB64,
                            generatedImageTitle: genImageTitle,
                            generatedImageSource: genImageSource,
                            modelLabel: model.provider == .appleOnDevice ? "Apple On-Device · Private" : "\(model.displayName) · \(model.provider.shortName)",
                            sources: usedSources.isEmpty ? nil : usedSources
                        )
                        chats[targetIdx].messages.append(reply)
                        chats[targetIdx].updatedAt = Date()
                        saveChats()
                        autoSyncIfConnected()
                        if !Task.isCancelled && settings.playBellSound {
                            AudioServicesPlaySystemSound(1057)
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        }
                        onComplete?(reply)
                    } else if !chats[targetIdx].messages.isEmpty {
                        chats[targetIdx].messages.removeLast()
                        if currentChatID == targetChatID {
                            prompt = finalText
                        }
                    }
                }
                draft = ""
                liveThinking = ""
                liveStatus = ""
                running = false
                activeTask = nil
            }

            do {
                // Direct Inline Picture Studio on iPhone (Apple ImagePlayground -> Gemini -> Pollinations -> Offline SVG!)
                if imageBase64 == nil, let drawReq = SharedVisualCore.detectDrawingRequest(in: finalText) {
                    liveStatus = "Drawing picture…"
                    if let generated = await IOSImageGenerator.generate(prompt: drawReq, geminiAPIKey: geminiKey, allowWeb: webEnabled) {
                        genImageB64 = generated.imageData.base64EncodedString()
                        genImageTitle = generated.title
                        genImageSource = generated.sourceLabel
                        draft = "Here is your picture!"
                        return
                    }
                }

                var effectiveHistory = history
                // On-Device Apple Calendar & Reminders Helper (100% local on iPhone!)
                if imageBase64 == nil {
                    let calRes = await IOSEventKitHelper.handleLocalScheduleHelper(for: finalText)
                    if let direct = calRes.directReply {
                        draft = direct
                        return
                    }
                    if let calCtx = calRes.contextBlock, var last = effectiveHistory.last {
                        last.content += "\n\n" + calCtx
                        effectiveHistory[effectiveHistory.count - 1] = last
                    }
                }

                // Offline BM25 + Semantic RAG retrieval over any long PDFs/CSVs/Voice Memos attached to this chat
                if !chatRAGDocs.isEmpty, var last = effectiveHistory.last {
                    let hits = DocumentRAG.search(query: finalText, in: chatRAGDocs, topK: 5, maxTotalChars: model.provider == .appleOnDevice ? 2200 : 5800)
                    let block = DocumentRAG.formatContextBlock(hits: hits)
                    if !block.isEmpty {
                        last.content += "\n\n" + block
                        effectiveHistory[effectiveHistory.count - 1] = last
                    }
                }
                // If user asked to draw while offline/rate-limited, instruct model to output clean colorful ```svg!
                if imageBase64 == nil && SharedVisualCore.detectDrawingRequest(in: finalText) != nil, var last = effectiveHistory.last {
                    last.content += "\n\n[LambDa Picture Studio (Offline): Output a complete, colorful ```svg fenced block with viewBox=\"0 0 640 480\", gradients, and layered shapes so LambDa displays your picture right inside chat. Never output Python code.]"
                    effectiveHistory[effectiveHistory.count - 1] = last
                }
                if webEnabled && imageBase64 == nil && SharedVisualCore.detectDrawingRequest(in: finalText) == nil && IOSWebResearch.shouldAutoSearch(prompt: finalText) {
                    liveStatus = finalText.contains("https://") ? "Reading link…" : "Searching public web…"
                    let cap = model.provider == .appleOnDevice ? 2000 : 5200
                    let excerpts = await IOSWebResearch.research(prompt: finalText, maxTotalChars: cap)
                    try Task.checkCancellation()
                    if !excerpts.isEmpty {
                        usedSources = excerpts.map(\.source)
                        let contextBlock = IOSWebResearch.formatContextBlock(excerpts: excerpts)
                        if var last = effectiveHistory.last {
                            last.content += "\n\n" + contextBlock
                            effectiveHistory[effectiveHistory.count - 1] = last
                        }
                    }
                }
                liveStatus = model.provider == .appleOnDevice ? "Thinking privately on iPhone…" : "LambDa is thinking…"

                if model.provider == .appleOnDevice {
                    try await IOSAppleOnDeviceEngine.streamReply(
                        systemPrompt: systemPrompt(for: mode),
                        history: effectiveHistory,
                        temperature: mode == .everyday ? 0.45 : 0.2,
                        onDelta: { delta in self.draft += delta }
                    )
                } else if model.provider == .ollama {
                    try await streamOllama(baseURL: ollamaURL, model: model, history: effectiveHistory, mode: mode)
                } else {
                    try await streamOpenAICompat(model: model, apiKey: apiKey, history: effectiveHistory, mode: mode)
                }
            } catch {
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func systemPrompt(for mode: IOSAppMode) -> String {
        let today = Date.now.formatted(date: .long, time: .omitted)
        var base: String
        switch mode {
        case .everyday:
            base = "You are LambDa, a warm, helpful, clear everyday AI assistant on iPhone. Today is \(today). Give friendly, practical, easy-to-read answers without unnecessary jargon."
        case .code:
            base = "You are LambDa, a sharp software engineering assistant on iPhone. Today is \(today). Give concise, accurate technical answers and clean Markdown code blocks."
        }
        base += " Rich inline elements supported in chat: ```mermaid diagrams, ```chart JSON (bar/line/pie/donut), ```svg illustrations (never output Python turtle code when asked to draw!), > [!TIP|NOTE|WARNING] callouts, $$ math, and - [x] checklists."
        let enabledMem = memories.filter(\.isEnabled)
        if !enabledMem.isEmpty {
            let memList = enabledMem.prefix(12).map { "- \($0.text)" }.joined(separator: "\n")
            base += "\n\nSaved local user preferences:\n\(memList)"
        }
        return base
    }

    private func streamOpenAICompat(model: IOSModelOption, apiKey: String, history: [IOSMessage], mode: IOSAppMode) async throws {
        guard let url = URL(string: model.provider.chatEndpoint) else {
            throw LambDaIssue.message("Invalid endpoint.")
        }
        var apiMsgs: [[String: Any]] = [["role": "system", "content": systemPrompt(for: mode)]]
        for m in history.suffix(18) {
            if m.role == "user", let b64 = m.imageBase64 {
                apiMsgs.append([
                    "role": "user",
                    "content": [
                        ["type": "text", "text": m.content],
                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                    ]
                ])
            } else {
                apiMsgs.append(["role": m.role, "content": m.content])
            }
        }

        let bodyData = try JSONSerialization.data(withJSONObject: [
            "model": model.modelID,
            "messages": apiMsgs,
            "stream": true,
            "temperature": mode == .everyday ? 0.5 : 0.2,
            "max_tokens": 2500
        ])

        let maxRetries = 2
        var lastError: Error? = nil

        for attempt in 0...maxRetries {
            try Task.checkCancellation()
            var req = URLRequest(url: url, timeoutInterval: 120)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            if model.provider == .openrouter {
                req.setValue("https://lambda-app.local", forHTTPHeaderField: "HTTP-Referer")
                req.setValue("LambDa iOS", forHTTPHeaderField: "X-Title")
            }
            req.httpBody = bodyData

            let conf = URLSessionConfiguration.ephemeral
            let session = URLSession(configuration: conf)
            let watchdog = StreamStallWatchdog()
            watchdog.start(initialTimeoutSeconds: 45, interTokenTimeoutSeconds: 35, onStall: { session.invalidateAndCancel() })
            defer {
                watchdog.stop()
                session.invalidateAndCancel()
            }

            var emittedAny = false
            do {
                let (bytes, resp) = try await session.bytes(for: req)
                if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    if StreamRetryPolicy.isRetryableHTTPStatus(http.statusCode) && attempt < maxRetries {
                        let wait = StreamRetryPolicy.backoffSeconds(attempt: attempt, retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After"))
                        liveStatus = "Busy on \(model.provider.shortName), retrying in \(String(format: "%.1f", wait))s…"
                        try await Task.sleep(for: .milliseconds(Int(wait * 1000)))
                        continue
                    }
                    if http.statusCode == 429 {
                        throw LambDaIssue.message("Free tier is momentarily busy on \(model.provider.shortName). Try again in a moment or switch models.")
                    }
                    if http.statusCode == 401 || http.statusCode == 403 {
                        throw LambDaIssue.message("Please check your free \(model.provider.shortName) key in Settings.")
                    }
                    throw LambDaIssue.message("\(model.provider.shortName) returned HTTP \(http.statusCode).")
                }

                var splitter = ThinkTagSplitter()
                for try await raw in bytes.lines {
                    watchdog.tick()
                    try Task.checkCancellation()
                    let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard line.hasPrefix("data:") else { continue }
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" { break }
                    guard let data = payload.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String {
                        throw LambDaIssue.message("\(model.provider.shortName): \(msg)")
                    }
                    guard let choices = obj["choices"] as? [[String: Any]],
                          let delta = choices.first?["delta"] as? [String: Any] else { continue }

                    let think = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String) ?? ""
                    if !think.isEmpty { emittedAny = true; liveThinking += think }
                    if let chunk = delta["content"] as? String, !chunk.isEmpty {
                        let s = splitter.push(chunk)
                        if !s.thinking.isEmpty { emittedAny = true; liveThinking += s.thinking }
                        if !s.content.isEmpty { emittedAny = true; draft += s.content }
                    }
                }
                let tail = splitter.flush()
                if !tail.thinking.isEmpty { liveThinking += tail.thinking }
                if !tail.content.isEmpty { draft += tail.content }
                return
            } catch {
                if Task.isCancelled { throw error }
                if watchdog.didStall {
                    let stallErr = LambDaIssue.message("\(model.provider.shortName) stopped sending tokens. Try again or switch models.")
                    if !emittedAny && attempt < maxRetries {
                        let wait = StreamRetryPolicy.backoffSeconds(attempt: attempt, retryAfterHeader: nil)
                        liveStatus = "Connection stalled — retrying \(model.provider.shortName)…"
                        try await Task.sleep(for: .milliseconds(Int(wait * 1000)))
                        lastError = stallErr
                        continue
                    }
                    throw stallErr
                }
                if !emittedAny && !(error is LambDaIssue) && attempt < maxRetries {
                    let wait = StreamRetryPolicy.backoffSeconds(attempt: attempt, retryAfterHeader: nil)
                    liveStatus = "Network hiccup — retrying \(model.provider.shortName)…"
                    try await Task.sleep(for: .milliseconds(Int(wait * 1000)))
                    lastError = error
                    continue
                }
                throw error
            }
        }
        throw lastError ?? LambDaIssue.message("\(model.provider.shortName) did not respond.")
    }

    private func streamOllama(baseURL: String, model: IOSModelOption, history: [IOSMessage], mode: IOSAppMode) async throws {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/api/chat") else {
            throw LambDaIssue.message("Set your Home Mac address in Settings first.")
        }
        var apiMsgs: [[String: Any]] = [["role": "system", "content": systemPrompt(for: mode)]]
        for m in history.suffix(12) {
            var entry: [String: Any] = ["role": m.role, "content": m.content]
            if m.role == "user", let b64 = m.imageBase64 { entry["images"] = [b64] }
            apiMsgs.append(entry)
        }
        var body: [String: Any] = [
            "model": model.modelID,
            "messages": apiMsgs,
            "stream": true,
            "options": ["num_ctx": 4096, "num_predict": 1800]
        ]
        if model.supportsThinking {
            let lower = model.modelID.lowercased()
            body["think"] = lower.hasPrefix("qwen3:") || lower.hasPrefix("deepseek-r1")
        }
        var req = URLRequest(url: url, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let session = URLSession(configuration: .ephemeral)
        let watchdog = StreamStallWatchdog()
        watchdog.start(initialTimeoutSeconds: 90, interTokenTimeoutSeconds: 40, onStall: { session.invalidateAndCancel() })
        defer {
            watchdog.stop()
            session.invalidateAndCancel()
        }

        do {
            let (bytes, resp) = try await session.bytes(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw LambDaIssue.message("Home Mac Ollama returned HTTP \(http.statusCode).")
            }

            var splitter = ThinkTagSplitter()
            for try await line in bytes.lines {
                watchdog.tick()
                try Task.checkCancellation()
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let err = obj["error"] as? String { throw LambDaIssue.message(err) }
                if let msg = obj["message"] as? [String: Any] {
                    if let t = msg["thinking"] as? String, !t.isEmpty { liveThinking += t }
                    if let c = msg["content"] as? String, !c.isEmpty {
                        let s = splitter.push(c)
                        if !s.thinking.isEmpty { liveThinking += s.thinking }
                        if !s.content.isEmpty { draft += s.content }
                    }
                }
                if (obj["done"] as? Bool) == true { break }
            }
            let tail = splitter.flush()
            if !tail.thinking.isEmpty { liveThinking += tail.thinking }
            if !tail.content.isEmpty { draft += tail.content }
        } catch {
            if Task.isCancelled { throw error }
            if watchdog.didStall {
                throw LambDaIssue.message("Home Mac stopped responding. Check that your Mac is awake and Ollama is running.")
            }
            throw error
        }
    }

    private func encodeJPEG(_ img: UIImage) -> String? {
        let maxDim: CGFloat = 1024
        let scale = min(1.0, maxDim / max(img.size.width, img.size.height))
        let newSize = CGSize(width: max(1, img.size.width * scale), height: max(1, img.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let resized = renderer.image { _ in img.draw(in: CGRect(origin: .zero, size: newSize)) }
        return resized.jpegData(compressionQuality: 0.82)?.base64EncodedString()
    }
}
