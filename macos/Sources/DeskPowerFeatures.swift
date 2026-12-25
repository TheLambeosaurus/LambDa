import SwiftUI
import Foundation
import AppKit
import UniformTypeIdentifiers

// MARK: - LambDa 5.0 Desk Extensions: Memory, Spaces, RAG, Routines, Writing Canvas, Worktrees, Hunk Diffs, GitHub, Auto-Routing, Sync & Auto-Update

extension Desk {
    // MARK: - Live Context Window Fill Telemetry

    var activeContextUsage: (usedTokens: Int, maxTokens: Int, ratio: Double) {
        let maxTok: Int
        if isUsingAppleOnDevice { maxTok = 3_500 }
        else if isUsingCloudModel { maxTok = 48_000 }
        else if isUsingSmartAuto { maxTok = max(settings.contextLength, 16_384) }
        else { maxTok = max(4096, settings.contextLength) }

        var used = 350 // system prompt & schemas baseline
        if let chat = activeChat {
            for m in chat.messages {
                used += ContextBudget.estimateTokens(m.effectivePromptForModel) + 8
                if let atts = m.attachments {
                    used += atts.filter(\.isImage).count * 512
                }
            }
        }
        used += ContextBudget.estimateTokens(prompt)
        for att in attachments {
            if let t = att.text { used += ContextBudget.estimateTokens(t) }
            if att.image != nil { used += 512 }
        }
        let ratio = min(1.0, Double(used) / Double(max(1, maxTok)))
        return (used, maxTok, ratio)
    }

    var isUsingSmartAuto: Bool {
        settings.selectedModel == SmartModelRouter.autoModelID
    }

    func buildRoutingCandidates() -> [RoutingCandidate] {
        var list: [RoutingCandidate] = []
        if ollamaOnline {
            for m in installedModels {
                let lower = m.name.lowercased()
                let isFast = lower.contains(":4b") || lower.contains(":3b") || lower.contains(":1.5b") || lower.contains("mini")
                list.append(RoutingCandidate(
                    id: m.name,
                    displayName: m.displayName,
                    isLocal: true,
                    isFast: isFast,
                    isCoding: m.isCodingSpecialized,
                    supportsVision: m.supportsVision,
                    supportsTools: m.supportsTools,
                    contextLength: m.contextLength ?? settings.contextLength,
                    measuredTPS: modelBenchmarks[m.name]?.tokensPerSecond
                ))
            }
        }
        if appleOnDeviceAvailability.isAvailable {
            list.append(RoutingCandidate(
                id: AppleOnDeviceEngine.modelID,
                displayName: AppleOnDeviceEngine.displayName,
                isLocal: true,
                isFast: true,
                isCoding: false,
                supportsVision: false,
                supportsTools: false,
                contextLength: 4096
            ))
        }
        for cm in configuredCloudModels {
            list.append(RoutingCandidate(
                id: cm.id,
                displayName: "\(cm.displayName) · \(cm.provider.shortName)",
                isLocal: false,
                isFast: cm.modelID.lowercased().contains("flash") || cm.provider == .groq || cm.provider == .cerebras,
                isCoding: cm.modelID.lowercased().contains("coder") || cm.modelID.lowercased().contains("codestral"),
                supportsVision: cm.supportsVision,
                supportsTools: cm.supportsTools,
                contextLength: cm.contextLength
            ))
        }
        return list
    }

    // MARK: - Local Memories

    func addMemory(_ text: String, category: MemoryCategory = .general) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if !memories.contains(where: { $0.text.lowercased() == clean.lowercased() }) {
            memories.insert(MemoryItem(text: clean, category: category), at: 0)
            KnowledgeStore.saveMemories(memories)
            triggerAutoSyncIfEnabled()
        }
    }

    func toggleMemory(id: UUID) {
        guard let idx = memories.firstIndex(where: { $0.id == id }) else { return }
        memories[idx].isEnabled.toggle()
        memories[idx].updatedAt = Date()
        KnowledgeStore.saveMemories(memories)
        triggerAutoSyncIfEnabled()
    }

    func deleteMemory(id: UUID) {
        memories.removeAll { $0.id == id }
        KnowledgeStore.saveMemories(memories)
        triggerAutoSyncIfEnabled()
    }

    // MARK: - Spaces & Long-Document RAG

    var activeSpace: SpaceCollection? {
        guard let sid = activeChat?.spaceID else { return nil }
        return spaces.first(where: { $0.id == sid })
    }

    var activeRAGDocuments: [IndexedDocument] {
        var docs = activeChat?.ragDocuments ?? []
        if let spaceDocs = activeSpace?.documents {
            docs.append(contentsOf: spaceDocs)
        }
        return docs
    }

    func createSpace(name: String, instructions: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let sp = SpaceCollection(name: clean, icon: "books.vertical.fill", instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        spaces.insert(sp, at: 0)
        KnowledgeStore.saveSpaces(spaces)
    }

    func deleteSpace(id: UUID) {
        spaces.removeAll { $0.id == id }
        for i in chats.indices where chats[i].spaceID == id {
            chats[i].spaceID = nil
        }
        KnowledgeStore.saveSpaces(spaces)
        save()
    }

    func assignSpaceToCurrentChat(_ spaceID: UUID?) {
        guard !chats.isEmpty else { return }
        chats[index].spaceID = spaceID
        save()
    }

    func addDocumentToSpace(spaceID: UUID) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .plainText, .commaSeparatedText, .rtf, .json, .xml, .sourceCode, UTType(filenameExtension: "docx") ?? .data]
        guard panel.runModal() == .OK else { return }
        guard let sIdx = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        for url in panel.urls {
            if let doc = DocumentImporter.importDocument(from: url) {
                spaces[sIdx].documents.removeAll { $0.name == doc.name }
                spaces[sIdx].documents.append(doc)
            }
        }
        spaces[sIdx].updatedAt = Date()
        KnowledgeStore.saveSpaces(spaces)
    }

    func removeDocumentFromSpace(spaceID: UUID, docID: UUID) {
        guard let sIdx = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        spaces[sIdx].documents.removeAll { $0.id == docID }
        spaces[sIdx].updatedAt = Date()
        KnowledgeStore.saveSpaces(spaces)
    }

    func removeRAGDocumentFromCurrentChat(docID: UUID) {
        guard !chats.isEmpty else { return }
        chats[index].ragDocuments?.removeAll { $0.id == docID }
        save()
    }

    // MARK: - 1-Click Saved Routines & Gentle Daily Scheduler

    func addRoutine(_ routine: SavedRoutine) {
        routines.insert(routine, at: 0)
        KnowledgeStore.saveRoutines(routines)
        triggerAutoSyncIfEnabled()
    }

    func deleteRoutine(id: UUID) {
        routines.removeAll { $0.id == id }
        KnowledgeStore.saveRoutines(routines)
        triggerAutoSyncIfEnabled()
    }

    func runRoutine(_ routine: SavedRoutine) {
        guard !running else { return }
        start()
        if routine.prefersWeb { settings.allowWebSearch = true }
        if routine.prefersEveryday && activeWorkspaceURL == nil {
            settings.experienceMode = .everyday
        }
        prompt = routine.prompt
        send()
        if let idx = routines.firstIndex(where: { $0.id == routine.id }) {
            routines[idx].lastRunDayKey = Self.todayDayKey()
            KnowledgeStore.saveRoutines(routines)
        }
    }

    static func todayDayKey() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }

    func checkDueScheduledRoutines() {
        guard !anyThreadRunning else { return }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        guard let hr = comps.hour, let min = comps.minute else { return }
        let today = Self.todayDayKey()
        for r in routines where r.isScheduled && r.lastRunDayKey != today {
            if hr > r.scheduleHour || (hr == r.scheduleHour && min >= r.scheduleMinute) {
                runRoutine(r)
                break
            }
        }
    }

    // MARK: - Writing Canvas (Open Message + Surgical AI Rewrite)

    func openInWritingCanvas(title: String, markdown: String) {
        canvasTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Draft" : title
        pushCanvasHistorySnapshot()
        canvasContent = markdown
        canvasPendingDiff = nil
        inspectorTab = .canvas
        settings.showRightPane = true
    }

    func pushCanvasHistorySnapshot() {
        let cur = canvasContent
        if canvasUndoStack.last != cur && !cur.isEmpty {
            canvasUndoStack.append(cur)
            if canvasUndoStack.count > 25 { canvasUndoStack.removeFirst() }
            canvasRedoStack.removeAll()
        }
    }

    func undoCanvasEdit() {
        guard let prev = canvasUndoStack.popLast() else { return }
        canvasRedoStack.append(canvasContent)
        canvasContent = prev
        canvasPendingDiff = nil
    }

    func redoCanvasEdit() {
        guard let next = canvasRedoStack.popLast() else { return }
        canvasUndoStack.append(canvasContent)
        canvasContent = next
        canvasPendingDiff = nil
    }

    func acceptCanvasPendingDiff() {
        guard let diff = canvasPendingDiff else { return }
        pushCanvasHistorySnapshot()
        if let r = diff.range, let swiftRange = Range(r, in: canvasContent) {
            canvasContent.replaceSubrange(swiftRange, with: diff.proposed)
        } else {
            canvasContent = diff.proposed
        }
        canvasPendingDiff = nil
    }

    func rejectCanvasPendingDiff() {
        canvasPendingDiff = nil
    }

    func rewriteCanvas(instruction: String, selectedRange: NSRange? = nil) {
        guard !canvasRewriting else { return }
        let full = canvasContent
        let targetText: String
        let effectiveRange: NSRange?
        if let r = selectedRange, r.length > 0, let sr = Range(r, in: full) {
            targetText = String(full[sr])
            effectiveRange = r
        } else {
            targetText = full.trimmingCharacters(in: .whitespacesAndNewlines)
            effectiveRange = nil
        }
        guard !targetText.isEmpty else { return }
        canvasRewriting = true
        let modelTag = isUsingSmartAuto
            ? (SmartModelRouter.chooseModel(
                prompt: instruction, hasImages: false, hasWorkspace: false,
                estimatedPromptTokens: ContextBudget.estimateTokens(targetText),
                prefersCodeMode: false, allowCloudFallback: true, candidates: buildRoutingCandidates()
            )?.modelID ?? settings.selectedModel)
            : settings.selectedModel

        let useApple = (modelTag == AppleOnDeviceEngine.modelID)
        let cloudSel = CloudModel.parseSelectionID(modelTag)
        let apiKey = cloudSel.flatMap { providerKeys[$0.provider] } ?? ""
        let baseURL = settings.ollamaBaseURL
        let caps = activeModelCapabilities
        let scopeNote = effectiveRange != nil ? "the highlighted excerpt" : "the document"
        let msgs: [[String: Any]] = [
            ["role": "system", "content": "You are an expert editor. Rewrite \(scopeNote) according to the instruction. Return ONLY the revised text with zero preamble or explanation."],
            ["role": "user", "content": "Instruction: \(instruction)\n\nText:\n\(targetText)"]
        ]

        Task {
            defer { canvasRewriting = false }
            do {
                let res: TurnResult
                if useApple {
                    res = try await AppleOnDeviceEngine.streamTurn(messages: msgs, maxTokens: 2200, temperature: 0.35, onContent: { _ in })
                } else if let cloudSel {
                    res = try await CloudClient.streamTurn(provider: cloudSel.provider, modelID: cloudSel.modelID, apiKey: apiKey, messages: msgs, tools: nil, maxTokens: 3200, temperature: 0.35, onThinking: { _ in }, onContent: { _ in })
                } else {
                    res = try await StreamEngine.streamTurn(baseURL: baseURL, model: modelTag, messages: msgs, tools: nil, supportsThinking: caps.contains("thinking"), reason: false, numCtx: max(8192, settings.contextLength), numPredict: 3200, temperature: 0.35, onThinking: { _ in }, onContent: { _ in })
                }
                let updated = res.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !updated.isEmpty {
                    canvasPendingDiff = (original: targetText, proposed: updated, range: effectiveRange)
                }
            } catch {
                problem = "Canvas edit failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - LambDa 6.0 Ecosystem Actions: Screen Snip, Audio Memo Transcription, RAM Unload & Everyday Mode

    func toggleExperienceMode() {
        if settings.experienceMode == .everyday {
            settings.experienceMode = .code
        } else {
            settings.experienceMode = .everyday
            compareMode = false
            if inspectorTab == .changes || inspectorTab == .files || inspectorTab == .terminal {
                inspectorTab = .browser
            }
        }
    }

    func captureScreenSnipToChat() {
        Task {
            if let png = await ScreenSnipHelper.captureInteractiveRegionPNG() {
                let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium).replacingOccurrences(of: ":", with: "-")
                attachScreenshotData(png, name: "Screen Snip \(stamp).png")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func transcribeAudioAttachment(_ url: URL) {
        guard !transcribingAudio else { return }
        transcribingAudio = true
        problem = ""
        let filename = url.lastPathComponent
        Task {
            defer { transcribingAudio = false }
            let res = await AudioMemoTranscriber.transcribe(url: url)
            switch res {
            case .success(let transcript):
                if transcript.utf8.count >= maxSingleFileBytes {
                    let doc = DocumentRAG.indexPlainText(transcript, sourceName: "\(filename) (Transcript).txt", sourcePath: url.path)
                    if !chats.isEmpty {
                        var list = chats[index].ragDocuments ?? []
                        list.removeAll { $0.name == doc.name }
                        list.append(doc)
                        chats[index].ragDocuments = list
                        save()
                    }
                } else {
                    attachments.append(FileInput(name: "\(filename) (Transcript).txt", text: transcript))
                }
                if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    prompt = "Summarize this voice recording with clear key takeaways and an action checklist."
                }
            case .failure(let err):
                problem = err.localizedDescription
            }
        }
    }

    func unloadRunningLocalModels() {
        let baseURL = settings.ollamaBaseURL
        let names = runningModels.isEmpty ? installedModels.prefix(3).map(\.name) : runningModels.map(\.name)
        guard !names.isEmpty else {
            ramStatusNotice = "No local models loaded in RAM."
            return
        }
        ramStatusNotice = "Unloading local models…"
        Task {
            let count = await OllamaRAMHelper.unloadModels(names, baseURL: baseURL)
            runningModels = await OllamaClient.listRunning(baseURL: baseURL)
            ramStatusNotice = count > 0 ? "Freed RAM (\(count) model\(count == 1 ? "" : "s") unloaded)" : "No models were active in RAM."
            try? await Task.sleep(for: .seconds(4))
            ramStatusNotice = ""
        }
    }

    // MARK: - Git Worktrees, Hunk-by-Hunk Diff Actions & GitHub CLI Integration

    func startIsolatedWorktreeThread(from basePath: String? = nil) {
        guard let sourcePath = basePath ?? activeChat?.workspacePath, !sourcePath.isEmpty else {
            problem = "Open a git project folder first to create an isolated worktree thread."
            return
        }
        let repoURL = URL(fileURLWithPath: sourcePath)
        let slug = activeChat?.title ?? "feature"
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                GitProTools.createIsolatedWorktree(from: repoURL, slug: slug)
            }.value
            switch res {
            case .success(let created):
                let wtChat = Chat(
                    customTitle: "Worktree: \(created.branch)",
                    workspacePath: created.worktreeURL.path,
                    worktreeBasePath: repoURL.path,
                    modelOverride: settings.selectedModel
                )
                chats.insert(wtChat, at: 0)
                current = wtChat.id
                if settings.experienceMode == .everyday { settings.experienceMode = .code }
                settings.codingMode = .agent
                save()
                await refreshWorkspaceState()
            case .failure(let err):
                problem = "Worktree failed: \(err.localizedDescription)"
            }
        }
    }

    func removeCurrentWorktree() {
        guard let chat = activeChat, let wtPath = chat.workspacePath, let basePath = chat.worktreeBasePath else { return }
        let wtURL = URL(fileURLWithPath: wtPath)
        let baseURL = URL(fileURLWithPath: basePath)
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                GitProTools.removeWorktree(worktreeURL: wtURL, baseRepo: baseURL)
            }.value
            switch res {
            case .success:
                chats[index].workspacePath = basePath
                chats[index].worktreeBasePath = nil
                save()
                await refreshWorkspaceState()
            case .failure(let err):
                problem = "Could not remove worktree: \(err.localizedDescription)"
            }
        }
    }

    func revertSingleDiffHunk(patch: String) {
        guard let root = activeWorkspaceURL else { return }
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                GitProTools.revertHunk(patch: patch, in: root)
            }.value
            switch res {
            case .success:
                await refreshWorkspaceState()
            case .failure(let err):
                problem = "Hunk revert failed: \(err.localizedDescription)"
            }
        }
    }

    func stageSingleDiffHunk(patch: String) {
        guard let root = activeWorkspaceURL else { return }
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                GitProTools.stageHunk(patch: patch, in: root)
            }.value
            switch res {
            case .success:
                await refreshWorkspaceState()
            case .failure(let err):
                problem = "Hunk stage failed: \(err.localizedDescription)"
            }
        }
    }

    func refreshGitHubStatus() async {
        guard let root = activeWorkspaceURL else {
            githubPRs = []
            githubRuns = []
            githubAvailable = false
            return
        }
        let res = await Task.detached(priority: .utility) {
            GitProTools.fetchGitHubStatus(in: root)
        }.value
        githubPRs = res.prs
        githubRuns = res.runs
        githubAvailable = res.available
    }

    func diagnoseFailedCIRun(_ run: GitHubRunSummary) {
        guard let root = activeWorkspaceURL, !running else { return }
        Task {
            let log = await Task.detached(priority: .userInitiated) {
                GitProTools.fetchFailedCILog(runID: run.id, in: root)
            }.value
            prompt = "Diagnose this failing GitHub Actions CI run (`\(run.name)` on branch `\(run.branch)`) and propose/apply the fix:\n\n```\n\(log)\n```"
            send()
        }
    }

    func reviewGitHubPR(_ pr: GitHubPRSummary) {
        guard let root = activeWorkspaceURL, !running else { return }
        Task {
            let comments = await Task.detached(priority: .userInitiated) {
                GitProTools.fetchPRComments(number: pr.number, in: root)
            }.value
            prompt = "Review GitHub PR #\(pr.number) (“\(pr.title)” on branch `\(pr.headRefName)`), address any open review comments, and check for bugs:\n\n\(comments)"
            send()
        }
    }

    func askToCreateGitHubPR() {
        guard !running else { return }
        prompt = "Inspect the current git branch, commits, and `git diff`, draft a crisp PR title & description, and run `gh pr create` to open a Pull Request (ask my approval before executing)."
        send()
    }

    // MARK: - Private iCloud Drive Sync & Bonjour LAN Discovery

    func syncWithiCloudNow() {
        guard let folder = LambDaICloudSync.iCloudDriveFolder else {
            syncStatusMessage = "iCloud Drive is not signed in on this Mac."
            return
        }
        let localChats = chats
        let localMem = memories
        let localRout = routines
        syncStatusMessage = "Syncing with iCloud Drive…"
        Task {
            let result: Result<(mergedChats: [Chat], mergedMemories: [MemoryItem], mergedRoutines: [SavedRoutine], importedCount: Int), Error> = await Task.detached(priority: .utility) {
                do {
                    return .success(try LambDaICloudSync.syncWithFolder(
                        folder: folder,
                        localChats: localChats,
                        localMemories: localMem,
                        localRoutines: localRout
                    ))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let merged):
                chats = merged.mergedChats
                memories = merged.mergedMemories
                routines = merged.mergedRoutines
                KnowledgeStore.saveMemories(memories)
                KnowledgeStore.saveRoutines(routines)
                save()
                let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
                syncStatusMessage = merged.importedCount > 0
                    ? "Synced \(merged.importedCount) update(s) · \(stamp)"
                    : "Synced cleanly · \(stamp)"
            case .failure(let err):
                syncStatusMessage = "Sync failed: \(err.localizedDescription)"
            }
        }
    }

    func triggerAutoSyncIfEnabled() {
        #if !QA
        guard settings.enableiCloudSync && LambDaICloudSync.isAvailable else { return }
        syncWithiCloudNow()
        #endif
    }

    func syncBonjourAdvertisement() {
        #if !QA
        if settings.shareOllamaOnLAN && ollamaOnline {
            BonjourOllamaBroadcaster.shared.start(ollamaBaseURL: settings.ollamaBaseURL)
        } else {
            BonjourOllamaBroadcaster.shared.stop()
        }
        #endif
    }

    // MARK: - 1-Click In-App Auto-Updater

    func installAvailableUpdate() {
        guard !installingUpdate, let zipURL = updateResult?.zipDownloadURL else { return }
        installingUpdate = true
        updateInstallStatus = "Preparing update…"
        updateError = ""
        Task {
            do {
                try await AppUpdater.downloadAndInstallUpdate(from: zipURL) { status in
                    Task { @MainActor in self.updateInstallStatus = status }
                }
                cleanupBeforeQuit()
                NSApp.terminate(nil)
            } catch {
                installingUpdate = false
                updateInstallStatus = ""
                updateError = error.localizedDescription
            }
        }
    }
}
