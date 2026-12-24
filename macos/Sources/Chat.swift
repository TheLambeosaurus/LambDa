import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Main Codex-Style 3-Pane Application View

struct Main: View {
    @ObservedObject var d = Desk.shared
    @State private var showLeftSidebar = true
    @State private var showParamsPopover = false
    @State private var showFilePickerPopover = false
    @State private var filePickerSearch = ""
    @State private var confirmDeleteID: UUID? = nil
    @State private var confirmUndoTurnID: UUID? = nil
    @State private var renameChatID: UUID? = nil
    @State private var renameText = ""
    @State private var isDropTargeted = false
    @State private var editingMessageID: UUID? = nil
    @State private var editingMessageText = ""
    @State private var copiedMessageID: UUID? = nil
    @StateObject private var voice = VoiceInputController()
    @StateObject private var speaker = SpeechReader()
    @FocusState private var composerFocused: Bool

    private var isEverydayMode: Bool { d.settings.experienceMode == .everyday }

    var body: some View {
        HSplitView {
            if showLeftSidebar {
                leftSidebarPane
                    .frame(minWidth: 140, idealWidth: 225, maxWidth: 320)
            }

            centerChatPane
                .frame(minWidth: 240, maxWidth: .infinity)

            if d.settings.showRightPane && !isEverydayMode {
                InspectorPane(desk: d)
                    .frame(minWidth: 200, idealWidth: 390, maxWidth: 680)
            }
        }
        .frame(minWidth: 360, minHeight: 400)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        d.handleDroppedOrPickedURL(url)
                    }
                }
            }
            return true
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    Color.teal.opacity(0.12)
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(.teal)
                        Text("Drop files, screenshots, or a project folder")
                            .font(.title3.bold())
                        Text("Folders open as your active coding workspace")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(28)
                    .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.teal, lineWidth: 2))
                }
                .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $d.showModelManager) {
            ModelManagerSheet(desk: d)
        }
        .alert("Delete this chat?", isPresented: Binding(get: { confirmDeleteID != nil }, set: { if !$0 { confirmDeleteID = nil } })) {
            Button("Delete", role: .destructive) {
                if let id = confirmDeleteID { d.deleteChat(id: id) }
                confirmDeleteID = nil
            }
            Button("Cancel", role: .cancel) { confirmDeleteID = nil }
        } message: {
            Text("This removes the conversation from your Mac.")
        }
        .alert("Rename Chat", isPresented: Binding(get: { renameChatID != nil }, set: { if !$0 { renameChatID = nil } })) {
            TextField("Chat title", text: $renameText)
            Button("Save") {
                if let id = renameChatID { d.renameChat(id: id, title: renameText) }
                renameChatID = nil
            }
            Button("Cancel", role: .cancel) { renameChatID = nil }
        }
        .alert("Undo All Edits From This Turn?", isPresented: Binding(get: { confirmUndoTurnID != nil }, set: { if !$0 { confirmUndoTurnID = nil } })) {
            Button("Undo Turn", role: .destructive) {
                if let id = confirmUndoTurnID { d.undoWholeTurn(messageID: id) }
                confirmUndoTurnID = nil
            }
            Button("Cancel", role: .cancel) { confirmUndoTurnID = nil }
        } message: {
            Text("Restores every file modified or created during this assistant turn back to its pre-turn state.")
        }
        .onAppear {
            composerFocused = true
            GlobalHotkeyController.shared.install(desk: d)
            if let u = Bundle.main.url(forResource: "LambDa", withExtension: "icns") ?? Bundle.main.url(forResource: "Everyday", withExtension: "icns") {
                NSApp.applicationIconImage = NSImage(contentsOf: u)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await d.refreshModels()
                await d.refreshWorkspaceState()
            }
        }
    }

    // MARK: - Left Pane: Chats Sidebar

    private var leftSidebarPane: some View {
        VStack(spacing: 0) {
            // Top actions
            HStack(spacing: 8) {
                Button {
                    d.start()
                    composerFocused = true
                } label: {
                    Label("New Chat", systemImage: "square.and.pencil")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .keyboardShortcut("n")
                .disabled(d.running)

                if !isEverydayMode {
                    Button {
                        d.selectWorkspaceFolder()
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut("o")
                    .help("Open Project Folder (⌘O)")
                    .disabled(d.running)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 8)

            // Search Chats
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search threads…", text: $d.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !d.searchQuery.isEmpty {
                    Button { d.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider()

            // Grouped Chat List
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groupedChats, id: \.title) { section in
                        Text(section.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 3)

                        ForEach(section.chats) { chat in
                            sidebarChatRow(chat)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .disabled(d.running)

            Divider()

            // Footer: Privacy Tier & Model Library Button
            VStack(spacing: 8) {
                HStack(spacing: 5) {
                    let tier = d.activePrivacyTier
                    let tierColor: Color = tier == .privateOnDevice ? .green : (tier == .cloudMayLog ? .orange : .blue)
                    Image(systemName: tier.systemIcon)
                        .font(.system(size: 10.5))
                        .foregroundStyle(tierColor)
                    if let cloud = d.activeCloudSelection {
                        Text("\(tier.shortLabel) · \(cloud.provider.shortName)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(tierColor)
                            .lineLimit(1)
                    } else if d.isUsingAppleOnDevice {
                        Text(d.settings.allowWebSearch ? "Private · Sandbox + Web" : "Private · Apple Sandbox")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .lineLimit(1)
                    } else if d.ollamaOnline {
                        Text(d.settings.allowWebSearch ? "Private · Local + Web" : "Private · Air-Gapped")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .lineLimit(1)
                    } else {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                        Text("Ollama Disconnected")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    if !d.isUsingCloudModel && !d.isUsingAppleOnDevice, let loaded = d.runningModels.first {
                        Text(loaded.name)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.teal)
                            .lineLimit(1)
                    }
                }
                .help(d.activePrivacyTier.explanation)

                Button {
                    d.showModelManager = true
                    Task { await d.refreshModels() }
                } label: {
                    let privateCount = d.installedModels.count + (d.appleOnDeviceAvailability.isAvailable ? 1 : 0)
                    HStack(spacing: 6) {
                        Image(systemName: d.activePrivacyTier.systemIcon)
                            .foregroundStyle(d.activePrivacyTier == .privateOnDevice ? Color.green : (d.activePrivacyTier == .cloudMayLog ? Color.orange : Color.blue))
                        Text(
                            d.configuredCloudModels.isEmpty
                                ? "Models (\(privateCount))"
                                : "Models (\(privateCount)+\(d.configuredCloudModels.count))"
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        if !d.pullingModels.isEmpty {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("⌘M")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("m")
            }
            .padding(10)
            .background(Color.primary.opacity(0.025))
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    private struct ChatSection {
        var title: String
        var chats: [Chat]
    }

    private var groupedChats: [ChatSection] {
        let q = d.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = q.isEmpty ? d.chats : d.chats.filter { chat in
            chat.title.localizedCaseInsensitiveContains(q)
                || (chat.workspaceName?.localizedCaseInsensitiveContains(q) ?? false)
                || chat.messages.contains { $0.content.localizedCaseInsensitiveContains(q) }
        }

        let cal = Calendar.current
        let pinned = filtered.filter(\.isPinned)
        let unpinned = filtered.filter { !$0.isPinned }
        var today: [Chat] = []
        var yesterday: [Chat] = []
        var week: [Chat] = []
        var older: [Chat] = []

        let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        for c in unpinned {
            if cal.isDateInToday(c.updatedAt) { today.append(c) }
            else if cal.isDateInYesterday(c.updatedAt) { yesterday.append(c) }
            else if c.updatedAt >= weekAgo { week.append(c) }
            else { older.append(c) }
        }

        var sections: [ChatSection] = []
        if !pinned.isEmpty { sections.append(ChatSection(title: "Pinned", chats: pinned)) }
        if !today.isEmpty { sections.append(ChatSection(title: "Today", chats: today)) }
        if !yesterday.isEmpty { sections.append(ChatSection(title: "Yesterday", chats: yesterday)) }
        if !week.isEmpty { sections.append(ChatSection(title: "Previous 7 Days", chats: week)) }
        if !older.isEmpty { sections.append(ChatSection(title: "Older", chats: older)) }
        return sections
    }

    private func sidebarChatRow(_ chat: Chat) -> some View {
        let isSelected = d.current == chat.id
        return Button {
            d.current = chat.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if chat.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.teal)
                    }
                    Text(chat.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.88))
                    Spacer(minLength: 4)
                    if isSelected && d.running {
                        ProgressView().controlSize(.mini)
                    }
                }
                HStack(spacing: 6) {
                    if let ws = chat.workspaceName {
                        Label(ws, systemImage: "folder")
                            .font(.system(size: 10))
                            .foregroundStyle(.teal)
                            .lineLimit(1)
                    }
                    if let model = chat.modelOverride {
                        Text(model)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if !chat.messages.isEmpty {
                        Text("\(chat.messages.count)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.teal.opacity(0.15) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isSelected ? Color.teal.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                d.togglePin(id: chat.id)
            } label: {
                Label(chat.isPinned ? "Unpin" : "Pin Chat", systemImage: chat.isPinned ? "pin.slash" : "pin")
            }
            Button {
                renameText = chat.title
                renameChatID = chat.id
            } label: {
                Label("Rename…", systemImage: "pencil")
            }
            Button {
                exportMarkdownFile(chatID: chat.id, defaultName: chat.title)
            } label: {
                Label("Export as Markdown…", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                confirmDeleteID = chat.id
            } label: {
                Label("Delete Chat", systemImage: "trash")
            }
        }
    }

    // MARK: - Center Pane: Current Chat & Composer

    private var centerChatPane: some View {
        VStack(spacing: 0) {
            centerTopBar
            Divider()
            if d.compareMode {
                CompareArenaView(desk: d)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                chatTranscriptScrollView
            }
            if let approval = d.pendingApproval {
                approvalBanner(approval)
            }
            composerArea
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Responsive Center Top Bar (Zero Cut-Off Buttons at Any Width!)

    private var centerTopBar: some View {
        VStack(spacing: 0) {
            if isEverydayMode {
                // Clean, calm Everyday Mode header — shrinks gracefully down to 240px!
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        sidebarToggleButton
                        modelPickerMenu(maxTitleWidth: 200)
                        Spacer(minLength: 4)
                        experienceModePicker
                        paramsPopoverButton
                    }
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            sidebarToggleButton
                            modelPickerMenu(maxTitleWidth: 160)
                            Spacer(minLength: 2)
                            paramsPopoverButton
                        }
                        HStack {
                            experienceModePicker
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else {
                // Code Mode: 1 row (wide) -> 2 rows (medium) -> scrollable ultra-compact 2 rows (narrow!)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        sidebarToggleButton
                        workspacePickerMenu(maxTitleWidth: 115)
                        codingModePicker
                        Spacer(minLength: 6)
                        modelPickerMenu(maxTitleWidth: 145)
                        thinkToggleButton
                        compareToggleButton
                        paramsPopoverButton
                        experienceModePicker
                        rightPaneToggleButton
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)

                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            sidebarToggleButton
                            modelPickerMenu(maxTitleWidth: 180)
                            Spacer(minLength: 4)
                            experienceModePicker
                            rightPaneToggleButton
                        }
                        HStack(spacing: 6) {
                            workspacePickerMenu(maxTitleWidth: 140)
                            codingModePicker
                            Spacer(minLength: 4)
                            thinkToggleButton
                            compareToggleButton
                            paramsPopoverButton
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)

                    VStack(spacing: 5) {
                        HStack(spacing: 6) {
                            sidebarToggleButton
                            modelPickerMenu(maxTitleWidth: 120)
                            Spacer(minLength: 2)
                            rightPaneToggleButton
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                experienceModePicker
                                workspacePickerMenu(maxTitleWidth: 110)
                                codingModePicker
                                thinkToggleButton
                                compareToggleButton
                                paramsPopoverButton
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private var sidebarToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { showLeftSidebar.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .foregroundStyle(showLeftSidebar ? .teal : .secondary)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("s", modifiers: [.command, .shift])
        .help("Toggle Chats Sidebar (⌘⇧S)")
    }

    private var experienceModePicker: some View {
        Picker("", selection: $d.settings.experienceMode) {
            ForEach(ExperienceMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 136)
        .fixedSize()
        .disabled(d.running)
        .onChange(of: d.settings.experienceMode) {
            if d.settings.experienceMode == .everyday {
                d.compareMode = false
            }
        }
        .help("Switch between clean Everyday chat and full Code workbench")
    }

    private var codingModePicker: some View {
        Picker("", selection: $d.settings.codingMode) {
            ForEach(CodingMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 108)
        .fixedSize()
        .disabled(d.running)
        .help(d.settings.codingMode.subtitle)
    }

    private func workspacePickerMenu(maxTitleWidth: CGFloat) -> some View {
        Menu {
            Button {
                d.selectWorkspaceFolder()
            } label: {
                Label("Open Project Folder…", systemImage: "folder.badge.plus")
            }
            if d.activeWorkspaceURL != nil {
                if let map = d.repoMap, !map.symbols.isEmpty {
                    Text("Repo Map: \(map.symbols.count) symbols indexed")
                        .font(.caption)
                }
                if let rules = d.projectRules {
                    Button {
                        d.openWorkspaceFilePreview(rules.filename)
                    } label: {
                        Label("Project Rules: \(rules.filename)", systemImage: "book.closed")
                    }
                }
                Button {
                    Task { await d.refreshWorkspaceState() }
                } label: {
                    Label("Refresh Files & Git Diff", systemImage: "arrow.clockwise")
                }
                Divider()
                Button(role: .destructive) {
                    d.setWorkspace(nil)
                } label: {
                    Label("Detach Workspace", systemImage: "xmark.circle")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: d.activeWorkspaceURL != nil ? "folder.fill" : "folder")
                    .foregroundStyle(d.activeWorkspaceURL != nil ? .teal : .secondary)
                Text(d.activeChat?.workspaceName ?? "Folder")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: maxTitleWidth, alignment: .leading)
                if let branch = d.workspaceBranch {
                    Text(branch)
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(1)
                        .frame(maxWidth: 64)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(d.running)
    }

    private func modelPickerMenu(maxTitleWidth: CGFloat) -> some View {
        let tier = d.activePrivacyTier
        let tierColor: Color = tier == .privateOnDevice ? .green : (tier == .cloudMayLog ? .orange : .blue)
        return Menu {
            Section("Private · On-Device (Nothing Leaves Your Mac)") {
                if d.appleOnDeviceAvailability.isAvailable {
                    Button {
                        d.selectedModel = AppleOnDeviceEngine.modelID
                    } label: {
                        HStack {
                            if d.isUsingAppleOnDevice {
                                Image(systemName: "checkmark")
                            }
                            Text("Apple On-Device  [Built-In Sandbox · Private]")
                        }
                    }
                } else {
                    Button {
                        d.modelManagerTab = .offline
                        d.showModelManager = true
                    } label: {
                        Label("Apple On-Device (\(d.appleOnDeviceAvailability.shortBadge))", systemImage: "lock.shield")
                    }
                }
                ForEach(d.installedModels) { model in
                    Button {
                        d.selectedModel = model.name
                    } label: {
                        HStack {
                            if model.name == d.selectedModel {
                                Image(systemName: "checkmark")
                            }
                            Text(modelMenuLabel(model))
                        }
                    }
                }
            }
            if !d.configuredCloudModels.isEmpty {
                Section("Free Online · Cloud (Sent to Provider Servers)") {
                    ForEach(d.configuredCloudModels) { model in
                        Button {
                            d.selectedModel = model.id
                        } label: {
                            HStack {
                                if model.id == d.selectedModel {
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
                d.modelManagerTab = .offline
                d.showModelManager = true
                Task { await d.refreshModels() }
            } label: {
                Label("Manage Private On-Device & Offline Models…", systemImage: "lock.shield")
            }
            Button {
                d.modelManagerTab = .freeOnline
                d.showModelManager = true
            } label: {
                Label("Connect Free Online Models (Gemini, OpenRouter, Groq…)", systemImage: "cloud")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tier.systemIcon)
                    .font(.caption)
                    .foregroundStyle(tierColor)
                Text(d.activeModelDisplayName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: maxTitleWidth, alignment: .leading)
                Text(tier.compactBadge)
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(tierColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(tierColor)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(tierColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(tierColor.opacity(0.24), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(d.running)
        .help("\(tier.shortLabel) — \(tier.explanation)")
    }

    @ViewBuilder
    private var thinkToggleButton: some View {
        if d.activeModelSupportsThinking {
            Toggle(isOn: $d.reason) {
                Image(systemName: "brain")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .tint(.purple)
            .fixedSize()
            .disabled(d.running)
            .help(d.reason ? "Thinking enabled (click to disable)" : "Enable step-by-step reasoning trace")
        }
    }

    private var compareToggleButton: some View {
        Button {
            d.compareMode.toggle()
            if d.compareMode { d.ensureValidCompareModelB() }
        } label: {
            Image(systemName: "rectangle.split.2x1")
                .foregroundStyle(d.compareMode ? .teal : .secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(d.running)
        .help("Side-by-Side Model Comparison (/compare)")
    }

    private var paramsPopoverButton: some View {
        Button {
            showParamsPopover.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Settings & Updates")
        .popover(isPresented: $showParamsPopover, arrowEdge: .bottom) {
            parametersPopoverView
        }
    }

    private var rightPaneToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { d.settings.showRightPane.toggle() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(d.settings.showRightPane ? .teal : .secondary)
                if !d.currentChatArtifacts.isEmpty {
                    Text("\(d.currentChatArtifacts.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.teal)
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .keyboardShortcut("\\")
        .help("Toggle Right Output Pane (⌘\\)")
    }

    private var parametersPopoverView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Coding & Model Parameters")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("Assistant Persona").font(.caption).foregroundStyle(.secondary)
                Picker("Persona", selection: $d.settings.persona) {
                    ForEach(AssistantPersona.allCases) { p in Text(p.rawValue).tag(p) }
                }
                .labelsHidden()
            }

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Context Window").font(.caption).foregroundStyle(.secondary)
                    Picker("Context", selection: $d.settings.contextLength) {
                        Text("4K (Fast)").tag(4096)
                        Text("8K (Balanced)").tag(8192)
                        Text("16K (Large)").tag(16384)
                        Text("32K (Heavy)").tag(32768)
                    }
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Temperature").font(.caption).foregroundStyle(.secondary)
                    Picker("Temp", selection: $d.settings.temperature) {
                        ForEach(TemperaturePreset.allCases) { t in Text(t.rawValue).tag(t) }
                    }
                    .labelsHidden()
                }
            }

            Toggle("Allow local models to search the web", isOn: $d.settings.allowWebSearch)
                .font(.system(size: 12.5))
            Toggle("Auto-approve workspace file edits", isOn: $d.settings.autoApproveEdits)
                .font(.system(size: 12.5))
            Toggle("Press Return to send (Shift+Return newline)", isOn: $d.settings.sendOnReturn)
                .font(.system(size: 12.5))

            VStack(alignment: .leading, spacing: 4) {
                Text("Custom Instructions (optional)").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $d.settings.customInstructions)
                    .font(.system(size: 12))
                    .frame(height: 68)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            }

            Divider()

            HStack {
                Button {
                    showParamsPopover = false
                    d.compactCurrentChat()
                } label: {
                    Label("Compact Thread (/compact)", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(d.running || (d.activeChat?.messages.count ?? 0) < 4)
                Spacer()
                Text("v\(AppUpdater.currentVersion) · ⌥Space")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Check for Updates (GitHub Releases)").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField("owner/repo", text: $d.settings.updateGitHubRepo)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                    Button(d.checkingUpdates ? "…" : "Check") {
                        d.checkForUpdates()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(d.checkingUpdates || d.settings.updateGitHubRepo.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !d.updateError.isEmpty {
                    Text(d.updateError).font(.caption2).foregroundStyle(.orange)
                } else if let res = d.updateResult {
                    HStack(spacing: 6) {
                        Image(systemName: res.hasUpdate ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(res.hasUpdate ? .teal : .green)
                            .font(.caption)
                        Text(res.hasUpdate ? "Update v\(res.latestVersion) available!" : "Up to date (v\(res.currentVersion))")
                            .font(.caption2)
                        Spacer()
                        if res.hasUpdate {
                            Link("Download", destination: res.downloadURL)
                                .font(.caption2.bold())
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    // MARK: - Chat Transcript

    private var chatTranscriptScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let chat = d.activeChat {
                        if chat.messages.isEmpty && !d.running {
                            emptyChatState
                        }

                        ForEach(Array(chat.messages.enumerated()), id: \.element.id) { idx, msg in
                            let isLastAssistant = (msg.role == "assistant" && idx == chat.messages.count - 1)
                            messageRow(msg, isLastAssistant: isLastAssistant)
                        }
                    }

                    if d.running {
                        liveAssistantStreamView
                    }

                    Color.clear.frame(height: 4).id("bottom")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: d.draft.count / 80) {
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: d.liveTools.count) {
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: d.running) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: d.current) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var emptyChatState: some View {
        VStack(spacing: 18) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 82, height: 82)
            } else {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 42))
                    .foregroundStyle(.teal)
            }

            VStack(spacing: 6) {
                Text("LambDa")
                    .font(.system(size: 27, weight: .bold))
                Text(
                    d.isUsingAppleOnDevice
                        ? "Running 100% privately inside Apple's on-device hardware sandbox — nothing leaves this Mac."
                        : (d.isUsingCloudModel
                            ? "Connected to \(d.activeModelDisplayName) (\(d.activeCloudSelection?.provider.shortName ?? "Free Online") · \(d.activePrivacyTier.shortLabel))."
                            : (d.ollamaOnline && !d.installedModels.isEmpty
                                ? "Running \(d.activeModelDisplayName) 100% privately & offline on this Mac."
                                : "Private on-device AI (Apple Intelligence & Ollama) plus free online cloud models."))
                )
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if d.ollamaCheckedOnce && !d.hasAnyReadyModel {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.teal)
                            .font(.title3)
                        Text("Choose How to Get Started (100% Free)")
                            .font(.headline)
                    }
                    Text("Use free online frontier models immediately (Gemini, OpenRouter, Groq, GitHub Models, Cerebras) or run 100% offline with Ollama.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 10) {
                        Button {
                            d.modelManagerTab = .freeOnline
                            d.showModelManager = true
                        } label: {
                            Label("Connect Free Online AI", systemImage: "cloud.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)

                        if d.ollamaInstalledLocally && !d.ollamaOnline {
                            Button {
                                d.startLocalOllama()
                            } label: {
                                Label(d.startingOllama ? "Starting…" : "Start Offline Ollama", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                            .disabled(d.startingOllama)
                        } else if d.ollamaOnline {
                            Button {
                                d.modelManagerTab = .offline
                                d.showModelManager = true
                            } label: {
                                Label("Download Offline Model", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                        } else {
                            Button {
                                d.installAndStartOllama()
                            } label: {
                                Label(d.installingOllama ? d.ollamaInstallStatus : "1-Click Install Ollama", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.bordered)
                            .disabled(d.installingOllama)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 560)
                .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.teal.opacity(0.32), lineWidth: 1))
            }

            // Responsive action buttons (wrap cleanly on narrow widths!)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    emptyStateButtons
                }
                VStack(spacing: 8) {
                    emptyStateButtons
                }
            }

            let starters: [(String, String, String)] = isEverydayMode ? [
                ("Write a message or email", "envelope", "Help me write a warm, clear message about "),
                ("Recipe from my kitchen", "fork.knife", "Give me an easy dinner recipe using these ingredients: "),
                ("Explain something simply", "lightbulb", "Explain this in simple everyday language: "),
                ("Plan a trip or weekend", "map", "Help me plan a fun, relaxed itinerary for ")
            ] : (d.activeWorkspaceURL != nil ? [
                ("Explore codebase", "map", "List the files in this project and explain its architecture clearly."),
                ("Review git diff", "arrow.triangle.branch", "Inspect the current git changes and flag any bugs or edge cases."),
                ("Write unit tests", "checkmark.shield", "Inspect the core logic in this workspace and write clean unit tests for it."),
                ("Find & fix bugs", "ant", "Search this codebase for potential bugs, error handling gaps, or race conditions.")
            ] : [
                ("Build a feature", "hammer", "Write a clean, well-structured Swift utility with unit tests for "),
                ("Debug code", "ant", "Help me find and fix a bug in this code:\n\n"),
                ("Build a live HTML UI", "sparkles.rectangle.stack", "Create a clean standalone HTML/CSS/JS interactive dashboard widget for "),
                ("Refactor & explain", "wand.and.stars", "Refactor this code for clarity and performance:\n\n")
            ])

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                ForEach(starters, id: \.0) { title, icon, template in
                    Button {
                        d.prompt = template
                        composerFocused = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: icon)
                                .foregroundStyle(.teal)
                                .frame(width: 22)
                            Text(title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(11)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 540)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 42)
    }

    @ViewBuilder
    private func messageRow(_ msg: Message, isLastAssistant: Bool) -> some View {
        if msg.role == "user" {
            userMessageView(msg)
        } else {
            assistantMessageView(msg, isLastAssistant: isLastAssistant)
        }
    }

    private func userMessageView(_ msg: Message) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            if editingMessageID == msg.id {
                VStack(alignment: .trailing, spacing: 8) {
                    TextEditor(text: $editingMessageText)
                        .font(.system(size: 14))
                        .frame(minHeight: 70, maxHeight: 160)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.teal, lineWidth: 1.5))
                    HStack(spacing: 8) {
                        Button("Cancel") { editingMessageID = nil }
                            .controlSize(.small)
                        Button("Save & Resend") {
                            let updated = editingMessageText
                            editingMessageID = nil
                            d.editAndResend(messageID: msg.id, newText: updated)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: 620)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    // Attachments (clean chips + image thumbnails instead of raw text walls!)
                    if let atts = msg.attachments, !atts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(atts) { att in
                                    attachmentRecordBadge(att)
                                }
                            }
                        }
                    } else if let legacyFile = msg.file {
                        Label(legacyFile, systemImage: "paperclip")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text(verbatim: msg.content)
                        .font(.system(size: 14.5))
                        .lineSpacing(3.5)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.teal.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.teal.opacity(0.24), lineWidth: 1))
                .frame(maxWidth: 660, alignment: .trailing)

                HStack(spacing: 10) {
                    if !d.running {
                        Button {
                            editingMessageID = msg.id
                            editingMessageText = msg.content
                        } label: {
                            Label("Edit", systemImage: "pencil").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    Button {
                        copyMessage(msg)
                    } label: {
                        Label(copiedMessageID == msg.id ? "Copied" : "Copy", systemImage: copiedMessageID == msg.id ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(copiedMessageID == msg.id ? .teal : .secondary)
                }
                .padding(.trailing, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func assistantMessageView(_ msg: Message, isLastAssistant: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.teal)
                    .frame(width: 22, height: 22)
                    .background(Color.teal.opacity(0.14), in: Circle())
                Text(msg.modelName ?? "LambDa")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                if !isEverydayMode, let tps = msg.tokensPerSecond, let tok = msg.tokenCount {
                    Text(String(format: "%.1f tok/s · %d tok", tps, tok))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button {
                    speaker.toggle(messageID: msg.id, text: msg.content)
                } label: {
                    Image(systemName: speaker.speakingMessageID == msg.id ? "speaker.slash.fill" : "speaker.wave.2")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(speaker.speakingMessageID == msg.id ? .teal : .secondary)
                .help(speaker.speakingMessageID == msg.id ? "Stop reading aloud" : "Read aloud")
                let undoCount = d.undoableFileCount(for: msg)
                if undoCount > 0 && !d.running && d.activeWorkspaceURL != nil {
                    Button {
                        confirmUndoTurnID = msg.id
                    } label: {
                        Label("Undo Turn (\(undoCount))", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Revert all \(undoCount) file(s) modified in this turn")
                }
                if isLastAssistant && !d.running {
                    Button {
                        d.regenerateLast()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Regenerate reply")
                }
                Button {
                    copyMessage(msg)
                } label: {
                    Image(systemName: copiedMessageID == msg.id ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copiedMessageID == msg.id ? .teal : .secondary)
                .help("Copy message")
            }

            // Collapsible Thinking Trace
            if let think = msg.thinking, !think.isEmpty {
                ThinkingDisclosureView(thinking: think, isLive: false)
            }

            // Tool Activity Pills
            if let tools = msg.toolCalls, !tools.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(tools) { tool in
                        inlineToolPill(tool)
                    }
                }
            }

            // Optional Web Sources
            if let refs = msg.sources, !refs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(refs.enumerated()), id: \.offset) { i, ref in
                            Link(destination: ref.url) {
                                HStack(spacing: 4) {
                                    Text("[\(i + 1)]").fontWeight(.semibold).foregroundStyle(.teal)
                                    Text(ref.url.host() ?? ref.title).lineLimit(1)
                                }
                                .font(.system(size: 11))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                            }
                            .help("\(ref.title)\n\(ref.url.absoluteString)")
                        }
                    }
                }
            }

            // Rich Markdown Body
            MarkdownView(text: msg.content) { lang, filename, code in
                focusCodeInRightPane(messageID: msg.id, language: lang, filename: filename, code: code)
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.065), lineWidth: 1))
    }

    private var liveAssistantStreamView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(d.status.isEmpty ? "Working locally…" : d.status)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(d.activeModelDisplayName)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.teal)
            }

            if !d.liveThinking.isEmpty {
                ThinkingDisclosureView(thinking: d.liveThinking, isLive: d.draft.isEmpty)
            }

            if !d.liveTools.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(d.liveTools) { tool in
                        inlineToolPill(tool)
                    }
                }
            }

            if !d.draft.isEmpty {
                MarkdownView(text: d.draft) { _, _, _ in
                    d.inspectorTab = .output
                    d.settings.showRightPane = true
                }
            }
        }
        .padding(14)
        .background(Color.teal.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.teal.opacity(0.22), lineWidth: 1))
    }

    private func inlineToolPill(_ tool: ToolActivity) -> some View {
        Button {
            if tool.unifiedDiff != nil || tool.name == "run_command" {
                d.selectedArtifactID = "tool-\(tool.id)"
                d.inspectorTab = .output
            } else {
                d.inspectorTab = .terminal
            }
            d.settings.showRightPane = true
        } label: {
            HStack(spacing: 7) {
                if tool.name == "web_search" || tool.name == "fetch_url" {
                    if tool.status == .running {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: tool.status == .completed ? "globe" : "exclamationmark.circle")
                            .foregroundStyle(tool.status == .completed ? .teal : .orange)
                            .font(.caption)
                    }
                } else {
                    switch tool.status {
                    case .running:
                        ProgressView().controlSize(.mini)
                    case .completed:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                    case .pendingApproval:
                        Image(systemName: "hand.raised.fill").foregroundStyle(.orange).font(.caption)
                    case .failed, .rejected:
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.caption)
                    case .reverted:
                        Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.secondary).font(.caption)
                    }
                }
                Text(tool.summary)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Spacer()
                if tool.addedLines > 0 || tool.removedLines > 0 {
                    HStack(spacing: 4) {
                        Text("+\(tool.addedLines)").foregroundStyle(.green)
                        Text("-\(tool.removedLines)").foregroundStyle(.red)
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                }
                Image(systemName: "arrow.right.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Codex-Style Approval Banner

    private func approvalBanner(_ approval: PendingToolApproval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: approval.isCommand ? "terminal.fill" : "doc.badge.gearshape.fill")
                    .foregroundStyle(.orange)
                Text(approval.isCommand ? "Approve Local Command?" : "Approve Workspace File Edit?")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Inspect →") {
                    d.selectedArtifactID = "tool-\(approval.activity.id)"
                    d.inspectorTab = .output
                    d.settings.showRightPane = true
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.teal)
            }

            Text(approval.commandText ?? approval.activity.summary)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 8) {
                Button {
                    d.resolveApproval(.approve)
                } label: {
                    Label("Approve", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .controlSize(.small)

                if !approval.isCommand {
                    Button("Allow Edits (This Chat)") {
                        d.resolveApproval(.approveAllEdits)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button("Reject", role: .destructive) {
                    d.resolveApproval(.reject)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.45), lineWidth: 1.2))
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
    }

    // MARK: - Composer Area

    private var composerArea: some View {
        VStack(spacing: 6) {
            if let cloudSel = d.activeCloudSelection {
                let tier = cloudSel.provider.privacyTier
                let isMayLog = tier == .cloudMayLog
                let tintColor: Color = isMayLog ? .orange : .blue
                HStack(spacing: 7) {
                    Image(systemName: tier.systemIcon)
                        .font(.caption)
                        .foregroundStyle(tintColor)
                    Text(
                        isMayLog
                            ? "Free Cloud (\(cloudSel.provider.shortName)) may log prompts — don't share private medical, financial, or personal info."
                            : "Free Cloud (\(cloudSel.provider.shortName)) · API no-training policy, but prompts still go to cloud servers."
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(isMayLog ? Color.orange : Color.secondary)
                    .lineLimit(2)
                    Spacer(minLength: 4)
                    if d.hasAnyPrivateModel && !d.running {
                        Button("Switch to Private") {
                            d.switchToBestPrivateModel()
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(tintColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(tintColor.opacity(0.25), lineWidth: 1))
                .padding(.horizontal, 18)
            }

            if d.web {
                HStack(spacing: 6) {
                    Image(systemName: "globe").foregroundStyle(.teal)
                    Text("Web mode (next message only) · Queries Bing/DuckDuckGo/Wikipedia or reads up to 3 public HTTPS links.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 20)
            }

            if !voice.statusMessage.isEmpty && !voice.isListening {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash").foregroundStyle(.orange).font(.caption)
                    Text(voice.statusMessage).font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button { voice.statusMessage = "" } label: { Image(systemName: "xmark").font(.caption2) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
            }

            if !d.problem.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(d.problem)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                    Spacer()
                    Button { d.problem = "" } label: {
                        Image(systemName: "xmark").font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 18)
            }

            if !d.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(d.attachments) { att in
                            composerAttachmentChip(att)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            // Inline @file autocomplete suggestions when typing @ in workspace
            if !inlineAtSuggestions.isEmpty && !d.running {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Attach workspace file (Tab or click)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    ForEach(inlineAtSuggestions) { entry in
                        Button {
                            applyInlineAtSuggestion(entry.relativePath)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text")
                                    .font(.caption)
                                    .foregroundStyle(.teal)
                                Text(entry.relativePath)
                                    .font(.system(size: 12, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Text(WorkspaceTools.formatBytes(entry.sizeBytes))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 5)
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.teal.opacity(0.35), lineWidth: 1))
                .padding(.horizontal, 18)
            }

            // Main Composer Box
            VStack(spacing: 8) {
                TextField(
                    d.compareMode
                        ? "Send one prompt to compare Model A vs Model B side by side…"
                        : (isEverydayMode
                            ? "Ask LambDa anything… (tap mic to talk or attach a photo)"
                            : (d.activeWorkspaceURL != nil
                                ? "Ask LambDa about \(d.activeWorkspaceURL!.lastPathComponent)… (type @file, /review, /commit, /compact)"
                                : "Message LambDa… (drop files or folders anytime, /models, /compare)")),
                    text: $d.prompt,
                    axis: .vertical
                )
                .focused($composerFocused)
                .lineLimit(1...9)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .disabled(d.running || d.compareRunning)
                .onKeyPress(.tab, phases: .down) { _ in
                    if let first = inlineAtSuggestions.first {
                        applyInlineAtSuggestion(first.relativePath)
                        return .handled
                    }
                    return .ignored
                }
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.command) {
                        submitComposer()
                        return .handled
                    }
                    if d.settings.sendOnReturn && press.modifiers.isEmpty {
                        submitComposer()
                        return .handled
                    }
                    return .ignored
                }

                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            // Attach Files/Images/Folder
                            Button { d.attach() } label: {
                                Image(systemName: "paperclip")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .disabled(d.running || d.web)
                            .help("Attach code files, PDFs, images, or a folder")

                            // Quick Workspace @File Picker
                            if !isEverydayMode && d.activeWorkspaceURL != nil {
                                Button {
                                    filePickerSearch = ""
                                    showFilePickerPopover.toggle()
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "at")
                                        Text("File")
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .disabled(d.running || d.web)
                                .help("Attach a file from your workspace")
                                .popover(isPresented: $showFilePickerPopover, arrowEdge: .top) {
                                    workspaceFilePickerPopover
                                }
                            }

                            // Offline Push-to-Talk Voice Dictation
                            Button {
                                voice.toggle(currentText: d.prompt) { updated in
                                    d.prompt = updated
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: voice.isListening ? "mic.fill" : "mic")
                                        .foregroundStyle(voice.isListening ? .red : .secondary)
                                    if voice.isListening {
                                        Text("Listening…")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.red)
                                    }
                                }
                                .padding(.horizontal, voice.isListening ? 7 : 2)
                                .padding(.vertical, 3)
                                .background(voice.isListening ? Color.red.opacity(0.14) : Color.clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(d.running || d.compareRunning)
                            .help(voice.isListening ? "Stop voice dictation" : "Offline push-to-talk voice coding")

                            // Paste Screenshot from Clipboard
                            Button {
                                if !d.pasteImageFromClipboard() {
                                    d.problem = "No image found on the clipboard."
                                }
                            } label: {
                                Image(systemName: "photo.on.rectangle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .disabled(d.running || d.web)
                            .help("Paste screenshot/image from clipboard")

                            // Persistent Web Research Toggle (lets local models search the web on demand!)
                            Toggle(isOn: $d.settings.allowWebSearch) {
                                Label(d.settings.allowWebSearch ? "Web On" : "Offline Only", systemImage: d.settings.allowWebSearch ? "globe" : "lock.shield")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .toggleStyle(.button)
                            .controlSize(.small)
                            .tint(.teal)
                            .disabled(d.running)
                            .help(
                                d.settings.allowWebSearch
                                    ? "Web Research ON — local models can search public docs/Stack Overflow/Wikipedia or read pasted HTTPS links while keeping your files and chat private on this Mac. Click to go 100% air-gapped."
                                    : "Strict Air-Gapped Offline — zero outbound web lookups. Click to let local models search the public internet to help solve problems."
                            )
                        }
                    }

                    if d.running || d.compareRunning {
                        Button {
                            if d.compareRunning { d.clearCompare() }
                            else { d.cancelCurrentJob() }
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button {
                            submitComposer()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(
                                    d.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary.opacity(0.45) : Color.teal
                                )
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(d.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help(d.settings.sendOnReturn ? "Send (Return or ⌘Return)" : "Send (⌘Return)")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.11), lineWidth: 1))
            .padding(.horizontal, 18)

            Text(
                isEverydayMode
                    ? "Press Return to send · Shift+Return for a new line · Web On lets local AI look up live answers"
                    : (d.settings.sendOnReturn
                        ? "Return to send · Shift+Return newline · @file · /web /review /commit /compact /compare · ⌥Space"
                        : "⌘Return to send · @file · /web /review /commit /compact /compare · ⌥Space")
            )
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
        }
        .padding(.top, 6)
    }

    private var workspaceFilePickerPopover: some View {
        VStack(spacing: 8) {
            TextField("Search workspace files…", text: $filePickerSearch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            let matches = filePickerSearch.isEmpty
                ? Array(d.workspaceFiles.prefix(40))
                : Array(d.workspaceFiles.filter { $0.relativePath.localizedCaseInsensitiveContains(filePickerSearch) }.prefix(40))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { entry in
                        Button {
                            d.attachWorkspaceFile(entry.relativePath)
                            showFilePickerPopover = false
                        } label: {
                            HStack {
                                Text(entry.relativePath)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Text(WorkspaceTools.formatBytes(entry.sizeBytes))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 220)
        }
        .padding(10)
        .frame(width: 320)
    }

    // MARK: - Attachment Chips & Helpers

    private func composerAttachmentChip(_ att: FileInput) -> some View {
        HStack(spacing: 6) {
            if let b64 = att.image, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "doc.text.fill")
                    .font(.caption)
                    .foregroundStyle(.teal)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(att.relativePath ?? att.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Text(WorkspaceTools.formatBytes(att.byteCount))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Button {
                d.removeAttachment(att.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func attachmentRecordBadge(_ att: AttachmentRecord) -> some View {
        Button {
            if let text = att.text, !text.isEmpty {
                let path = att.relativePath ?? att.name
                d.previewedWorkspaceFile = (path: path, content: text, language: WorkspaceTools.languageForPath(path))
                d.inspectorTab = .files
                d.settings.showRightPane = true
            }
        } label: {
            HStack(spacing: 6) {
                if let b64 = att.imageBase64, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: "paperclip")
                        .font(.caption)
                        .foregroundStyle(.teal)
                }
                Text(att.relativePath ?? att.name)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(att.text != nil ? "Click to inspect attached file in Right Pane" : att.name)
    }

    private func copyMessage(_ msg: Message) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(msg.content, forType: .string)
        copiedMessageID = msg.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedMessageID == msg.id { copiedMessageID = nil }
        }
    }

    private func focusCodeInRightPane(messageID: UUID, language: String, filename: String?, code: String) {
        if let match = d.currentChatArtifacts.first(where: { art in
            if case .code(_, let c, _) = art.kind { return art.messageID == messageID && c == code }
            return false
        }) {
            d.selectedArtifactID = match.id
        }
        d.inspectorTab = .output
        d.settings.showRightPane = true
    }

    private func modelMenuLabel(_ model: InstalledModel) -> String {
        var tags: [String] = []
        if model.isCodingSpecialized { tags.append("Code") }
        if model.supportsTools { tags.append("Tools") }
        if model.supportsThinking { tags.append("Think") }
        if model.supportsVision { tags.append("Vision") }
        let meta = tags.isEmpty ? String(format: "%.1f GB", model.sizeGB) : "\(String(format: "%.1f GB", model.sizeGB)) · \(tags.joined(separator: "·"))"
        return "\(model.displayName)  [\(meta)]"
    }

    @ViewBuilder
    private var emptyStateButtons: some View {
        if !isEverydayMode && d.activeWorkspaceURL == nil {
            Button {
                d.selectWorkspaceFolder()
            } label: {
                Label("Open Project Folder", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
        }
        Button {
            d.modelManagerTab = .freeOnline
            d.showModelManager = true
        } label: {
            Label("Free Online Models", systemImage: "cloud")
        }
        .buttonStyle(.bordered)
        Button {
            d.modelManagerTab = .offline
            d.showModelManager = true
        } label: {
            Label("Offline Models (\(d.installedModels.count))", systemImage: "cpu")
        }
        .buttonStyle(.bordered)
    }

    private var activeAtToken: (range: Range<String.Index>, query: String)? {
        guard d.activeWorkspaceURL != nil, !d.prompt.isEmpty else { return nil }
        guard let atIdx = d.prompt.lastIndex(of: "@") else { return nil }
        // Require @ at start of prompt or preceded by whitespace
        if atIdx > d.prompt.startIndex {
            let prev = d.prompt[d.prompt.index(before: atIdx)]
            if !prev.isWhitespace { return nil }
        }
        let after = d.prompt[d.prompt.index(after: atIdx)...]
        if after.contains(where: \.isWhitespace) { return nil }
        return (atIdx..<d.prompt.endIndex, String(after))
    }

    private var inlineAtSuggestions: [WorkspaceFileEntry] {
        guard let tok = activeAtToken else { return [] }
        let matches = tok.query.isEmpty
            ? d.workspaceFiles
            : d.workspaceFiles.filter { $0.relativePath.localizedCaseInsensitiveContains(tok.query) }
        return Array(matches.prefix(6))
    }

    private func applyInlineAtSuggestion(_ path: String) {
        if let tok = activeAtToken {
            d.prompt.replaceSubrange(tok.range, with: "`\(path)` ")
        }
        d.attachWorkspaceFile(path)
    }

    private func submitComposer() {
        if d.compareMode {
            d.sendCompare()
        } else {
            d.send()
        }
    }

    private func exportMarkdownFile(chatID: UUID, defaultName: String) {
        let md = d.exportChatMarkdown(id: chatID)
        let panel = NSSavePanel()
        let safeName = defaultName.replacingOccurrences(of: "/", with: "-").prefix(40)
        panel.nameFieldStringValue = "\(safeName).md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? md.write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - Collapsible Thinking Drawer

struct ThinkingDisclosureView: View {
    let thinking: String
    let isLive: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Image(systemName: "brain")
                        .font(.system(size: 11))
                    Text(isLive ? "Thinking locally…" : "Thought process")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("(\(thinking.count) chars)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .foregroundStyle(.purple)
            }
            .buttonStyle(.plain)

            if expanded {
                ScrollView {
                    Text(verbatim: thinking)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 220)
                .padding(10)
                .background(Color.purple.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.purple.opacity(0.18), lineWidth: 1))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.purple.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }
}

#if !QA
@main struct LambDaApp: App {
    var body: some Scene {
        Window("LambDa", id: "main") {
            Main()
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)

        MenuBarExtra("LambDa", systemImage: "sparkles.rectangle.stack") {
            QuickAskView(desk: Desk.shared)
        }
        .menuBarExtraStyle(.window)
    }
}
#endif
