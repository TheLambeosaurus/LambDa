import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Seamless Codex Full-Bleed Hidden Titlebar Window Configurator (Configure ONCE per NSWindow — Never Mutate on updateNSView!)

private final class CodexWindowHelperView: NSView {
    private weak var configuredWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, configuredWindow !== window else { return }
        configuredWindow = window
        if window.titleVisibility != .hidden {
            window.titleVisibility = .hidden
        }
        if !window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = true
        }
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        if window.isMovableByWindowBackground {
            window.isMovableByWindowBackground = false
        }
    }
}

private struct CodexWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        CodexWindowHelperView(frame: .zero)
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        // Intentional no-op: mutating NSWindow.styleMask inside updateNSView causes an infinite SwiftUI transaction loop!
    }
}

// MARK: - Main Codex-Style 3-Pane Application View

struct Main: View {
    @ObservedObject var d = Desk.shared
    @ObservedObject var browser = Desk.shared.browser
    @State private var showLeftSidebar = true
    @State private var isCompactWidth = false
    @State private var compactAutoHiddenWorkbench = false
    @State private var collapsedProjects: Set<String> = []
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
    @StateObject private var liveVoice = LiveVoiceChatController()
    @StateObject private var speaker = SpeechReader()
    @FocusState private var composerFocused: Bool

    private var isEverydayMode: Bool { d.settings.experienceMode == .everyday }
    private var showWorkbenchPane: Bool { d.settings.showRightPane && !compactAutoHiddenWorkbench }

    var body: some View {
        HSplitView {
            if showLeftSidebar {
                leftSidebarPane
                    .frame(minWidth: 150, idealWidth: 205, maxWidth: 290)
            }

            if showWorkbenchPane && d.settings.workbenchOnLeft {
                InspectorPane(desk: d)
                    .frame(minWidth: 260, idealWidth: 460, maxWidth: 820)
            }

            centerChatPane
                .frame(minWidth: 280, maxWidth: .infinity)

            if showWorkbenchPane && !d.settings.workbenchOnLeft {
                InspectorPane(desk: d)
                    .frame(minWidth: 260, idealWidth: 460, maxWidth: 820)
            }
        }
        .frame(minWidth: 320, minHeight: 380)
        .ignoresSafeArea(.container, edges: .top)
        .background(CodexWindowConfigurator())
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { adaptLayout(for: geo.size.width) }
                    .onChange(of: geo.size.width) { adaptLayout(for: geo.size.width) }
            }
        )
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
                    Color.blue.opacity(0.10)
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.primary)
                        Text("Drop files, screenshots, or a project folder")
                            .font(.title3.bold())
                        Text("Folders open as your active coding workspace")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(28)
                    .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.blue.opacity(0.65), lineWidth: 1.5))
                }
                .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $d.showModelManager) {
            ModelManagerSheet(desk: d)
        }
        .sheet(isPresented: $d.showKnowledgeSheet) {
            KnowledgeManagerSheet(desk: d, tab: d.knowledgeSheetTab)
        }
        .sheet(isPresented: $d.showOnboarding) {
            OnboardingWizardSheet(desk: d)
        }
        .sheet(isPresented: $d.showCommandPalette) {
            CommandPaletteSheet(desk: d, onTriggerLiveVoice: {
                voice.stop()
                speaker.stop()
                liveVoice.toggle { spoken in
                    d.prompt = spoken
                    d.send()
                }
            })
        }
        .onChange(of: d.draft) {
            if liveVoice.isActive {
                liveVoice.consumeStreamingDraft(d.draft)
            }
        }
        .onChange(of: d.running) {
            if liveVoice.isActive && !d.running {
                if let lastText = d.activeChat?.messages.last(where: { $0.role == "assistant" })?.content {
                    liveVoice.finishAssistantReply(lastText)
                } else {
                    liveVoice.startListeningTurn()
                }
            }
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
            d.handleAppDidBecomeActive()
        }
    }

    // MARK: - Left Pane: Codex Project-Grouped Threads Sidebar

    private var leftSidebarPane: some View {
        VStack(spacing: 0) {
            // Unified 44pt Header Row clearing macOS traffic lights cleanly
            HStack(spacing: 6) {
                Spacer()
                sidebarToggleButton
            }
            .padding(.leading, 76)
            .padding(.trailing, 10)
            .frame(height: CodexTheme.headerHeight)

            Divider().opacity(0.6)

            // Codex Primary Sidebar Navigation (New thread · Open project)
            VStack(spacing: 2) {
                Button {
                    d.start()
                    composerFocused = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(width: 16)
                        Text("New thread")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Text("⌘N")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("n")

                Button {
                    d.openNewProjectThread()
                    composerFocused = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(width: 16)
                        Text("Open project")
                            .font(.system(size: 12.5, weight: .regular))
                        Spacer()
                        Text("⌘O")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("o")

                Button {
                    d.knowledgeSheetTab = .memory
                    d.showKnowledgeSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "books.vertical")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 16)
                        Text("Memory, Spaces & Routines")
                            .font(.system(size: 12, weight: .regular))
                            .lineLimit(1)
                        Spacer()
                        if !d.memories.isEmpty || !d.spaces.isEmpty {
                            Text("\(d.memories.count + d.spaces.count)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)

            // Quiet Search Box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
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
            .padding(.vertical, 5.5)
            .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            // Project-Grouped & Chronological Threads List
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(projectSidebarGroups) { group in
                        let isCollapsed = collapsedProjects.contains(group.id)
                        HStack(spacing: 5) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    if isCollapsed { collapsedProjects.remove(group.id) }
                                    else { collapsedProjects.insert(group.id) }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 10)
                                    if group.workspacePath != nil {
                                        Image(systemName: "folder")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(group.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if let wsPath = group.workspacePath {
                                if !isEverydayMode {
                                    Button {
                                        d.startIsolatedWorktreeThread(from: wsPath)
                                    } label: {
                                        Image(systemName: "arrow.triangle.branch")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18, height: 18)
                                    }
                                    .buttonStyle(.plain)
                                    .help("New isolated git worktree thread in \(group.title)")
                                }

                                Button {
                                    d.startInWorkspace(path: wsPath)
                                    composerFocused = true
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .help("New thread in \(group.title)")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 9)
                        .padding(.bottom, 3)

                        if !isCollapsed {
                            ForEach(group.chats) { chat in
                                sidebarChatRow(chat, showFolderSubtitle: false)
                            }
                        }
                    }

                    // 1-Click Saved Routines Quick Section
                    if !d.routines.isEmpty && d.searchQuery.isEmpty {
                        HStack {
                            Text("Routines")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                d.knowledgeSheetTab = .routines
                                d.showKnowledgeSheet = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Manage & schedule saved routines")
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                        .padding(.bottom, 3)

                        ForEach(d.routines.prefix(4)) { routine in
                            Button {
                                d.runRoutine(routine)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: routine.icon)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 14)
                                    Text(routine.title)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .foregroundStyle(.primary.opacity(0.85))
                                    Spacer(minLength: 2)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(d.running)
                        }
                    }
                }
                .padding(.bottom, 8)
            }

            Divider().opacity(0.6)

            // Unified Codex Settings Footer Row
            Button {
                d.modelManagerTab = .general
                d.showModelManager = true
                Task { await d.refreshModels() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Text("Settings")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    if !d.pullingModels.isEmpty {
                        CalmSpinner(size: 11)
                    } else {
                        let tier = d.activePrivacyTier
                        let dotColor: Color = tier == .privateOnDevice ? .green : (tier == .cloudMayLog ? .orange : .blue)
                        HStack(spacing: 5) {
                            Circle().fill(dotColor).frame(width: 6, height: 6)
                            Text(d.isUsingCloudModel ? "Cloud" : "Local")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",")
            .help("Settings, Local & Free Online Models, and MCP Tools (⌘,)")

            // Keep ⌘M shortcut wired directly to Local Models tab, ⌘K to Command Palette, ⌘⇧L to Screen Snip
            Button("") {
                d.modelManagerTab = .offline
                d.showModelManager = true
                Task { await d.refreshModels() }
            }
            .keyboardShortcut("m")
            .frame(width: 0, height: 0)
            .opacity(0)

            Button("") {
                d.showCommandPalette.toggle()
            }
            .keyboardShortcut("k")
            .frame(width: 0, height: 0)
            .opacity(0)

            Button("") {
                d.captureScreenSnipToChat()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .frame(width: 0, height: 0)
            .opacity(0)
        }
        .background(CodexTheme.sidebarBg)
    }

    private struct SidebarThreadGroup: Identifiable {
        var id: String
        var title: String
        var workspacePath: String?
        var chats: [Chat]
    }

    private var projectSidebarGroups: [SidebarThreadGroup] {
        let q = d.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = q.isEmpty ? d.chats : d.chats.filter { chat in
            chat.title.localizedCaseInsensitiveContains(q)
                || (chat.workspaceName?.localizedCaseInsensitiveContains(q) ?? false)
                || chat.messages.contains { $0.content.localizedCaseInsensitiveContains(q) }
        }

        let pinned = filtered.filter(\.isPinned)
        let unpinned = filtered.filter { !$0.isPinned }

        var groups: [SidebarThreadGroup] = []
        if !pinned.isEmpty {
            groups.append(SidebarThreadGroup(id: "__pinned__", title: "Pinned", workspacePath: nil, chats: pinned))
        }

        // Group workspace-bound threads by project folder (ordered by most recently active thread)
        var byProject: [String: [Chat]] = [:]
        var projectOrder: [String] = []
        var standalone: [Chat] = []
        for chat in unpinned {
            if let ws = chat.workspacePath, !ws.isEmpty {
                if byProject[ws] == nil { projectOrder.append(ws) }
                byProject[ws, default: []].append(chat)
            } else {
                standalone.append(chat)
            }
        }

        for ws in projectOrder {
            if let list = byProject[ws], !list.isEmpty {
                let name = URL(fileURLWithPath: ws).lastPathComponent
                groups.append(SidebarThreadGroup(id: "proj:\(ws)", title: name, workspacePath: ws, chats: list))
            }
        }

        if !standalone.isEmpty {
            groups.append(SidebarThreadGroup(id: "__threads__", title: "Threads", workspacePath: nil, chats: standalone))
        }
        return groups
    }

    private func relativeTime(_ date: Date) -> String {
        let secs = max(0, Int(Date().timeIntervalSince(date)))
        if secs < 60 { return "now" }
        if secs < 3600 { return "\(secs / 60)m" }
        if secs < 86400 { return "\(secs / 3600)h" }
        return "\(secs / 86400)d"
    }

    private func sidebarChatRow(_ chat: Chat, showFolderSubtitle: Bool = false) -> some View {
        let isSelected = d.current == chat.id
        return Button {
            d.current = chat.id
        } label: {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    if chat.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    Text(chat.title)
                        .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.82))
                    Spacer(minLength: 4)
                    if d.needsApproval(chatID: chat.id) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                            .help("Waiting for approval in this thread")
                    } else if d.isRunning(chatID: chat.id) {
                        CalmSpinner(size: 10)
                    } else {
                        Text(relativeTime(chat.updatedAt))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                if showFolderSubtitle, let ws = chat.workspaceName {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 9))
                        Text(ws)
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? CodexTheme.elevatedBg : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .padding(.horizontal, 8)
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
            .disabled(d.isRunning(chatID: chat.id))
        }
    }

    // MARK: - Center Pane: Codex Active Thread & Composer

    private var centerChatPane: some View {
        VStack(spacing: 0) {
            centerTopBar
            Divider().opacity(0.6)
            if d.compareMode {
                CompareArenaView(desk: d)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                chatTranscriptScrollView
            }
            if let approval = d.pendingApproval {
                approvalBanner(approval)
            }
            if browser.waitingForUserMessage != nil || browser.pendingAction != nil {
                browserAttentionChatBanner
            }
            composerArea
        }
        .background(CodexTheme.canvasBg)
    }

    // MARK: - Unified 44pt Codex Thread Header

    private var totalDiffStats: (added: Int, removed: Int) {
        d.gitChanges.reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
    }

    private var centerTopBar: some View {
        let showHeaderBrowserButton = !showWorkbenchPane || d.inspectorTab != .browser
        let browserNeedsAttention = browser.waitingForUserMessage != nil || browser.pendingAction != nil
        return HStack(spacing: 8) {
            if !showLeftSidebar {
                sidebarToggleButton
                Button {
                    d.start()
                    composerFocused = true
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("New thread (⌘N)")
            }

            // Thread Title (Codex signature — clean SwiftUI ellipsis truncation)
            let threadTitle = (d.activeChat?.messages.isEmpty == false) ? (d.activeChat?.title ?? "New thread") : "New thread"
            Text(threadTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if let wsName = d.activeChat?.workspaceName, !isCompactWidth {
                Button {
                    filePickerSearch = ""
                    showFilePickerPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                        Text(wsName)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Browse attached project folder")
            }

            Spacer(minLength: 6)

            // Signature Codex +N -M Diff Pill when workspace has changes
            let diffStats = totalDiffStats
            if !d.gitChanges.isEmpty && !isCompactWidth {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        compactAutoHiddenWorkbench = false
                        d.inspectorTab = .changes
                        d.settings.showRightPane = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("+\(diffStats.added)").foregroundStyle(.green)
                        Text("-\(diffStats.removed)").foregroundStyle(.red)
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Inspect \(d.gitChanges.count) modified file(s)")
            }

            // Direct Browser quick toggle — hidden when Right Pane is already open on Browser (zero duplication!)
            if showHeaderBrowserButton {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        compactAutoHiddenWorkbench = false
                        d.inspectorTab = .browser
                        d.settings.showRightPane = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "safari")
                            .font(.system(size: 12))
                        if !isCompactWidth {
                            Text("Browser")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        if browserNeedsAttention {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, isCompactWidth ? 6 : 8)
                    .padding(.vertical, 4.5)
                    .background(
                        browserNeedsAttention ? Color.orange.opacity(0.16) : CodexTheme.subtleHover,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .foregroundStyle(browserNeedsAttention ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Open Live Browser Pane")
            }

            // Right Inspector Toggle (⌘\)
            codeDrawerButton

            if !showLeftSidebar {
                paramsPopoverButton
            }
        }
        .padding(.leading, showLeftSidebar ? 14 : 76)
        .padding(.trailing, 12)
        .frame(height: CodexTheme.headerHeight)
    }

    private var codeDrawerButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                if showWorkbenchPane {
                    d.settings.showRightPane = false
                } else {
                    compactAutoHiddenWorkbench = false
                    d.settings.showRightPane = true
                }
            }
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 13))
                .foregroundStyle(showWorkbenchPane ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .background(showWorkbenchPane ? CodexTheme.elevatedBg : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .keyboardShortcut("\\")
        .help("Toggle Right Output & Browser Pane (⌘\\)")
    }

    private var sidebarToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { showLeftSidebar.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13))
                .foregroundStyle(showLeftSidebar ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .background(showLeftSidebar ? CodexTheme.elevatedBg : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .keyboardShortcut("s", modifiers: [.command, .shift])
        .help("Toggle Threads Sidebar (⌘⇧S)")
    }

    private func adaptLayout(for width: CGFloat) {
        // Ignore unmeasured initial frame (width == 0) so we never wipe saved pane preferences!
        guard width > 80 else { return }
        let compact = width < 540
        if isCompactWidth != compact { isCompactWidth = compact }
        if compact {
            if showLeftSidebar { showLeftSidebar = false }
            if !compactAutoHiddenWorkbench { compactAutoHiddenWorkbench = true }
        } else {
            if compactAutoHiddenWorkbench { compactAutoHiddenWorkbench = false }
            if width < 860 && showLeftSidebar && d.settings.showRightPane {
                showLeftSidebar = false
            }
        }
    }

    private func modelPickerMenu(maxTitleWidth: CGFloat) -> some View {
        let tier = d.activePrivacyTier
        let tierColor: Color = tier == .privateOnDevice ? .green : (tier == .cloudMayLog ? .orange : .blue)
        return HStack(spacing: 6) {
            Circle()
                .fill(tierColor)
                .frame(width: 7.5, height: 7.5)
            Menu {
                Section("Smart Automatic Routing") {
                    Button {
                        d.selectedModel = SmartModelRouter.autoModelID
                    } label: {
                        HStack {
                            if d.isUsingSmartAuto { Image(systemName: "checkmark") }
                            Text("Auto (Smart Route)  [Picks Best Local/Cloud Model]")
                        }
                    }
                }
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
                Text(d.activeModelDisplayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isCompactWidth ? 105 : maxTitleWidth, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 7))
        .fixedSize()
        .disabled(d.running)
        .help("\(tier.shortLabel) — \(tier.explanation)")
    }

    private var paramsPopoverButton: some View {
        Button {
            d.modelManagerTab = .general
            d.showModelManager = true
            Task { await d.refreshModels() }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Settings, Models & MCP Tools (⌘,)")
    }

    // MARK: - Chat Transcript

    private var chatTranscriptScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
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

                    Color.clear.frame(height: 18).id("bottom")
                }
                .padding(.horizontal, isCompactWidth ? 14 : 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 740, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: d.draft.count / 160) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: d.liveTools.count) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: d.liveImages.count) {
                proxy.scrollTo("bottom", anchor: .bottom)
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
            // Crisp minimal Codex-style emblem
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(CodexTheme.cardBg)
                    .frame(width: 48, height: 48)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(CodexTheme.border, lineWidth: 1))
                Text("λ")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
            }

            VStack(spacing: 5) {
                Text(isEverydayMode ? "How can I help?" : "Let’s build")
                    .font(.system(size: 24, weight: .semibold))
                Text(
                    d.isUsingAppleOnDevice
                        ? "Apple On-Device · Private on this Mac"
                        : (d.isUsingCloudModel
                            ? "\(d.activeModelDisplayName) · \(d.activePrivacyTier.shortLabel)"
                            : (d.ollamaOnline && !d.installedModels.isEmpty
                                ? "\(d.activeModelDisplayName) · Local & private"
                                : "Local on-device AI & free online models"))
                )
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }

            if d.ollamaCheckedOnce && !d.hasAnyReadyModel {
                VStack(spacing: 12) {
                    Text("Get Started (100% Free)")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Connect a free online model in 30 seconds or install local Ollama for 100% private offline AI.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 8) {
                        Button {
                            d.modelManagerTab = .freeOnline
                            d.showModelManager = true
                        } label: {
                            Label("Free Online AI", systemImage: "cloud")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)

                        if d.ollamaInstalledLocally && !d.ollamaOnline {
                            Button {
                                d.startLocalOllama()
                            } label: {
                                Label(d.startingOllama ? "Starting…" : "Start Ollama", systemImage: "play.fill")
                            }
                            .buttonStyle(.bordered)
                            .disabled(d.startingOllama)
                        } else if d.ollamaOnline {
                            Button {
                                d.modelManagerTab = .offline
                                d.showModelManager = true
                            } label: {
                                Label("Offline Models", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button {
                                d.installAndStartOllama()
                            } label: {
                                Label(d.installingOllama ? d.ollamaInstallStatus : "Install Ollama", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.bordered)
                            .disabled(d.installingOllama)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 480)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(CodexTheme.border, lineWidth: 1))
            }

            let starters: [(String, String, String)] = isEverydayMode ? [
                ("Draw a picture", "paintbrush.pointed", "Draw a colorful parrot sitting on a tropical branch"),
                ("Write a message", "envelope", "Help me write a warm, clear message about "),
                ("Browse & complete a web task", "safari", "Open this link in the browser and help me "),
                ("Explain something simply", "lightbulb", "Explain this in simple everyday language: ")
            ] : (d.activeWorkspaceURL != nil ? [
                ("Explore codebase", "map", "List the files in this project and explain its architecture clearly."),
                ("Review git diff", "arrow.triangle.branch", "Inspect the current git changes and flag any bugs or edge cases."),
                ("Write unit tests", "checkmark.shield", "Inspect the core logic in this workspace and write clean unit tests for it.")
            ] : [
                ("Build a feature", "hammer", "Write a clean, well-structured Swift utility with unit tests for "),
                ("Automate a browser task", "safari", "Open this website in the browser pane and help me "),
                ("Debug code", "ant", "Help me find and fix a bug in this code:\n\n")
            ])

            VStack(spacing: 7) {
                ForEach(starters, id: \.0) { title, icon, template in
                    Button {
                        d.prompt = template
                        composerFocused = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: icon)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Text(title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 420)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 64)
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
                        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue.opacity(0.65), lineWidth: 1.5))
                    HStack(spacing: 8) {
                        Button("Cancel") { editingMessageID = nil }
                            .controlSize(.small)
                        Button("Save & Resend") {
                            let updated = editingMessageText
                            editingMessageID = nil
                            d.editAndResend(messageID: msg.id, newText: updated)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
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

                    SelectableRichTextView(
                        attributedText: MarkdownAttributedBuilder.buildPlainUserText(msg.content),
                        signature: msg.content.hashValue,
                        wrapsLines: true,
                        fitContentWidth: true,
                        onOpenLink: { d.openURLInBrowser($0) }
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(CodexTheme.border, lineWidth: 1))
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
                    .foregroundStyle(copiedMessageID == msg.id ? Color.primary : Color.secondary)
                }
                .padding(.trailing, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func assistantMessageView(_ msg: Message, isLastAssistant: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Calm Codex Header
            HStack(spacing: 6) {
                Text("λ")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(msg.modelName ?? "LambDa")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            // Collapsible Thinking Trace
            if let think = msg.thinking, !think.isEmpty {
                ThinkingDisclosureView(thinking: think, isLive: false)
            }

            // Borderless Quiet Codex Tool Traces
            if let tools = msg.toolCalls, !tools.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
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
                            Button {
                                d.openURLInBrowser(ref.url)
                            } label: {
                                HStack(spacing: 4) {
                                    Text("[\(i + 1)]").fontWeight(.semibold).foregroundStyle(.secondary)
                                    Text(ref.url.host() ?? ref.title).lineLimit(1)
                                }
                                .font(.system(size: 11))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(CodexTheme.cardBg, in: Capsule())
                                .overlay(Capsule().stroke(CodexTheme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .help("Open \(ref.title) in LambDa Browser\n\(ref.url.absoluteString)")
                        }
                    }
                }
            }

            // Inline Generated / Drawn Pictures right inside the chat bubble
            if let images = msg.generatedImages, !images.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(images) { record in
                        GeneratedImageCard(record: record)
                    }
                }
            }

            // Parallel Sub-Agents Synthesis Breakdown
            if let runs = msg.subAgentRuns, !runs.isEmpty {
                SubAgentsProgressCard(runs: runs)
            }

            // Rich Markdown Body directly on the Quiet Canvas
            if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownView(
                    text: msg.content,
                    onOpenURL: { d.openURLInBrowser($0) },
                    onOpenCodeInOutput: { lang, filename, code in
                        focusCodeInRightPane(messageID: msg.id, language: lang, filename: filename, code: code)
                    }
                )
            }

            // Codex Turn Diff Summary Footer (when files were modified in this turn)
            let undoCount = d.undoableFileCount(for: msg)
            if undoCount > 0 {
                let editTools = (msg.toolCalls ?? []).filter { $0.unifiedDiff != nil }
                let turnAdded = editTools.reduce(0) { $0 + $1.addedLines }
                let turnRemoved = editTools.reduce(0) { $0 + $1.removedLines }
                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.gearshape")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text("Edited \(undoCount) \(undoCount == 1 ? "file" : "files")")
                        .font(.system(size: 12, weight: .medium))
                    if turnAdded > 0 || turnRemoved > 0 {
                        HStack(spacing: 4) {
                            Text("+\(turnAdded)").foregroundStyle(.green)
                            Text("-\(turnRemoved)").foregroundStyle(.red)
                        }
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                    Spacer()
                    Button("Review diff") {
                        d.inspectorTab = .changes
                        d.settings.showRightPane = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                    if !d.running && d.activeWorkspaceURL != nil {
                        Button("Undo") {
                            confirmUndoTurnID = msg.id
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(CodexTheme.border, lineWidth: 1))
            }

            // Quiet Bottom Action Strip
            HStack(spacing: 14) {
                Button {
                    speaker.toggle(messageID: msg.id, text: msg.content)
                } label: {
                    Label(speaker.speakingMessageID == msg.id ? "Stop" : "Listen", systemImage: speaker.speakingMessageID == msg.id ? "speaker.slash.fill" : "speaker.wave.2")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(speaker.speakingMessageID == msg.id ? Color.primary : Color.secondary)

                Button {
                    copyMessage(msg)
                } label: {
                    Label(copiedMessageID == msg.id ? "Copied" : "Copy", systemImage: copiedMessageID == msg.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copiedMessageID == msg.id ? Color.primary : Color.secondary)

                Button {
                    d.openInWritingCanvas(title: d.activeChat?.title ?? "Draft", markdown: msg.content)
                } label: {
                    Label("Canvas", systemImage: "doc.richtext")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Edit side-by-side in Writing Canvas, polish with AI, or export PDF")

                Menu {
                    Button {
                        AppleMailHandoff.openDraftInMail(subject: d.activeChat?.title ?? "Draft from LambDa", bodyMarkdown: msg.content)
                    } label: {
                        Label("Open Draft in Apple Mail", systemImage: "envelope")
                    }
                    Button {
                        DocumentExportHelper.copyRichText(title: d.activeChat?.title ?? "LambDa", markdown: msg.content)
                    } label: {
                        Label("Copy Rich Text (for Mail & Notes)", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        Task {
                            await DocumentExportHelper.exportPDF(title: d.activeChat?.title ?? "LambDa", markdown: msg.content)
                        }
                    } label: {
                        Label("Export Clean PDF…", systemImage: "arrow.down.doc")
                    }
                    Button {
                        DocumentExportHelper.printDocument(title: d.activeChat?.title ?? "LambDa", markdown: msg.content)
                    } label: {
                        Label("Print…", systemImage: "printer")
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(.secondary)

                if isLastAssistant && !d.running {
                    Button {
                        d.regenerateLast()
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private var liveAssistantStreamView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CalmSpinner(size: 13)
                Text(d.status.isEmpty ? "Working locally…" : d.status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if !d.liveThinking.isEmpty {
                ThinkingDisclosureView(thinking: d.liveThinking, isLive: d.draft.isEmpty)
            }

            if d.liveTools.count >= 2 {
                LiveTaskChecklistCard(tools: d.liveTools)
            } else if !d.liveTools.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(d.liveTools) { tool in
                        inlineToolPill(tool)
                    }
                }
            }

            if !d.liveSubAgents.isEmpty {
                SubAgentsProgressCard(runs: d.liveSubAgents)
            }

            if !d.liveImages.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(d.liveImages) { record in
                        GeneratedImageCard(record: record)
                    }
                }
            }

            if !d.draft.isEmpty {
                MarkdownView(
                    text: d.draft,
                    onOpenURL: { d.openURLInBrowser($0) },
                    onOpenCodeInOutput: { _, _, _ in
                        d.inspectorTab = .output
                        d.settings.showRightPane = true
                    }
                )
            }
        }
        .padding(.vertical, 4)
    }

    private func inlineToolPill(_ tool: ToolActivity) -> some View {
        Button {
            if VisualTools.toolNames.contains(tool.name) {
                // Picture is already rendered inline in chat; no need to force the right pane open
                return
            } else if AgentBrowserController.toolNames.contains(tool.name) {
                d.inspectorTab = .browser
            } else if tool.unifiedDiff != nil || tool.name == "run_command" || tool.name == "web_search" || tool.name == "fetch_url" {
                d.selectedArtifactID = "tool-\(tool.id)"
                d.inspectorTab = .output
            } else {
                d.inspectorTab = .terminal
            }
            d.settings.showRightPane = true
        } label: {
            HStack(spacing: 7) {
                if VisualTools.toolNames.contains(tool.name) {
                    if tool.status == .running {
                        CalmSpinner(size: 11)
                    } else {
                        Image(systemName: tool.status == .completed ? "paintbrush.pointed.fill" : "exclamationmark.circle")
                            .foregroundStyle(tool.status == .completed ? Color.blue : Color.orange)
                            .font(.caption)
                    }
                } else if AgentBrowserController.toolNames.contains(tool.name) {
                    if tool.status == .running {
                        CalmSpinner(size: 11)
                    } else if tool.status == .pendingApproval {
                        Image(systemName: "person.badge.key.fill").foregroundStyle(.orange).font(.caption)
                    } else {
                        Image(systemName: tool.status == .completed ? "safari" : "exclamationmark.circle")
                            .foregroundStyle(tool.status == .completed ? Color.secondary : Color.orange)
                            .font(.caption)
                    }
                } else if tool.name == "web_search" || tool.name == "fetch_url" {
                    if tool.status == .running {
                        CalmSpinner(size: 11)
                    } else {
                        Image(systemName: tool.status == .completed ? "globe" : "exclamationmark.circle")
                            .foregroundStyle(tool.status == .completed ? Color.secondary : Color.orange)
                            .font(.caption)
                    }
                } else {
                    switch tool.status {
                    case .running:
                        CalmSpinner(size: 11)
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
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if tool.addedLines > 0 || tool.removedLines > 0 {
                    HStack(spacing: 4) {
                        Text("+\(tool.addedLines)").foregroundStyle(.green)
                        Text("-\(tool.removedLines)").foregroundStyle(.red)
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2.5)
            .contentShape(Rectangle())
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
                .foregroundStyle(.blue)
            }

            Text(approval.commandText ?? approval.activity.summary)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 8) {
                Button {
                    d.resolveApproval(.approve)
                } label: {
                    Label("Approve", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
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

    @ViewBuilder
    private var browserAttentionChatBanner: some View {
        if let waitMsg = browser.waitingForUserMessage {
            HStack(spacing: 10) {
                Image(systemName: "person.badge.key.fill").foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Action needed in Browser pane")
                        .font(.system(size: 12, weight: .semibold))
                    Text(waitMsg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                if !d.settings.showRightPane || d.inspectorTab != .browser {
                    Button("Show Browser") {
                        d.inspectorTab = .browser
                        d.settings.showRightPane = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("Continue") {
                    browser.resolveUserWait(.proceed)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.blue.opacity(0.32), lineWidth: 1))
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
        } else if let act = browser.pendingAction {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(act.actionTitle)
                        .font(.system(size: 12, weight: .semibold))
                    Text("\(act.targetDescription) (\(act.host))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Approve") {
                    browser.resolvePendingAction(approved: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                Button("Reject", role: .destructive) {
                    browser.resolvePendingAction(approved: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.orange.opacity(0.4), lineWidth: 1))
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Quiet Canvas Composer (Single + Menu · Clean Pill)

    private var hasComposerContextChips: Bool {
        !d.attachments.isEmpty || d.reason || !d.settings.allowWebSearch || d.activeSpace != nil || !d.activeRAGDocuments.isEmpty
    }

    private var composerArea: some View {
        VStack(spacing: 7) {
            if let cloudSel = d.activeCloudSelection, cloudSel.provider.privacyTier == .cloudMayLog {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.icloud.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("Free cloud (\(cloudSel.provider.shortName)) may log prompts — avoid private info.")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if d.hasAnyPrivateModel && !d.running {
                        Button(isCompactWidth ? "Private" : "Switch to Private") {
                            d.switchToBestPrivateModel()
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                        .controlSize(.mini)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.25), lineWidth: 1))
            }

            if liveVoice.isActive {
                HStack(spacing: 8) {
                    Image(systemName: liveVoice.phase == .listening ? "waveform.circle.fill" : (liveVoice.phase == .speaking ? "speaker.wave.2.fill" : "brain"))
                        .foregroundStyle(liveVoice.phase == .listening ? .red : .blue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Live Voice Chat · \(liveVoice.phase.rawValue)")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(liveVoice.liveTranscript.isEmpty ? liveVoice.statusMessage : liveVoice.liveTranscript)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if liveVoice.phase == .speaking {
                        Button("Interrupt") {
                            liveVoice.interruptAndListen()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Button("End Voice") {
                        liveVoice.stop()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue.opacity(0.28), lineWidth: 1))
            }

            if d.transcribingAudio {
                HStack(spacing: 7) {
                    CalmSpinner(size: 11)
                    Text("Transcribing voice memo privately on your Mac…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 9))
            }

            if !d.ramStatusNotice.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip").font(.caption).foregroundStyle(.green)
                    Text(d.ramStatusNotice).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 8)
            }

            if !voice.statusMessage.isEmpty && !voice.isListening {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash").foregroundStyle(.orange).font(.caption)
                    Text(voice.statusMessage).font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button { voice.statusMessage = "" } label: { Image(systemName: "xmark").font(.caption2) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }

            if !d.problem.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(d.problem)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                    Spacer()
                    if !d.running, let fallback = d.nextFallbackModel() {
                        Button("Retry on \(fallback.label.prefix(24))") {
                            d.retryOnFallbackModel(fallback.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .help("Switch to \(fallback.label) and retry your message")
                    }
                    Button { d.problem = "" } label: {
                        Image(systemName: "xmark").font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }

            // Active context chips (only visible when attachments or overrides are active)
            if hasComposerContextChips {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if d.reason {
                            HStack(spacing: 4) {
                                Image(systemName: "brain").font(.caption2).foregroundStyle(.purple)
                                Text("Thinking").font(.system(size: 11, weight: .medium)).foregroundStyle(.purple)
                                Button { d.reason = false } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.purple.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.purple.opacity(0.10), in: Capsule())
                        }

                        if !d.settings.allowWebSearch {
                            Button { d.settings.allowWebSearch = true } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.shield").font(.caption2).foregroundStyle(.green)
                                    Text("Air-Gapped Offline").font(.system(size: 11, weight: .medium)).foregroundStyle(.green)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Click to re-enable Web Research for local models")
                        }

                        if let sp = d.activeSpace {
                            HStack(spacing: 4) {
                                Image(systemName: sp.icon).font(.caption2).foregroundStyle(.blue)
                                Text("Space: \(sp.name)").font(.system(size: 11, weight: .medium)).foregroundStyle(.blue)
                                Button { d.assignSpaceToCurrentChat(nil) } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.blue.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.blue.opacity(0.10), in: Capsule())
                        }

                        ForEach(d.activeChat?.ragDocuments ?? []) { doc in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text.magnifyingglass").font(.caption2).foregroundStyle(.teal)
                                Text("\(doc.name) · \(doc.pageCount)p").font(.system(size: 11, weight: .medium)).foregroundStyle(.teal)
                                Button { d.removeRAGDocumentFromCurrentChat(docID: doc.id) } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.teal.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.teal.opacity(0.10), in: Capsule())
                        }

                        ForEach(d.attachments) { att in
                            composerAttachmentChip(att)
                        }
                    }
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
                                    .foregroundStyle(.secondary)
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
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
            }

            // Iconic Codex Two-Row Composer Card
            VStack(spacing: 8) {
                TextField(
                    d.compareMode
                        ? "Compare two models side by side…"
                        : "Ask LambDa anything…",
                    text: $d.prompt,
                    axis: .vertical
                )
                .focused($composerFocused)
                .lineLimit(1...8)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .padding(.horizontal, 4)
                .padding(.top, 2)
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

                // Codex Bottom Control Bar inside Composer Card
                HStack(spacing: 6) {
                    Menu {
                        Button { d.attach() } label: {
                            Label("Attach File, Photo, PDF or Voice Memo…", systemImage: "paperclip")
                        }
                        Button {
                            d.captureScreenSnipToChat()
                        } label: {
                            Label("Capture Screen Area (⌘⇧L)", systemImage: "camera.viewfinder")
                        }
                        Button {
                            if !d.pasteImageFromClipboard() {
                                d.problem = "No image found on the clipboard."
                            }
                        } label: {
                            Label("Paste Image from Clipboard", systemImage: "photo.on.rectangle")
                        }
                        Button {
                            d.showCommandPalette = true
                        } label: {
                            Label("Command Palette… (⌘K)", systemImage: "command")
                        }
                        Button { d.selectWorkspaceFolder() } label: {
                            Label(d.activeWorkspaceURL == nil ? "Open Project Folder…" : "Change Project Folder…", systemImage: "folder.badge.plus")
                        }
                        .keyboardShortcut("o")
                        if d.activeWorkspaceURL != nil {
                            Button {
                                filePickerSearch = ""
                                showFilePickerPopover = true
                            } label: {
                                Label("Attach Workspace @File…", systemImage: "at")
                            }
                        }
                        Divider()
                        Button {
                            d.compareMode.toggle()
                            if d.compareMode { d.ensureValidCompareModelB() }
                        } label: {
                            Label(d.compareMode ? "Exit Compare Mode" : "Compare Two Models…", systemImage: "rectangle.split.2x1")
                        }
                        Button {
                            d.showModelManager = true
                            Task { await d.refreshModels() }
                        } label: {
                            Label("Manage Models… (⌘M)", systemImage: "cpu")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 26, height: 26)
                    .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 7))
                    .fixedSize()
                    .disabled(d.running || d.compareRunning)
                    .help("Attach files, open project folder & tools")

                    // Model Picker anchored directly inside composer bottom bar (Codex style)
                    modelPickerMenu(maxTitleWidth: 165)

                    if !isCompactWidth {
                        if d.activeModelSupportsThinking {
                            Button {
                                d.reason.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "brain")
                                        .font(.system(size: 10.5))
                                    Text("Think")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(d.reason ? CodexTheme.elevatedBg : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(d.reason ? Color.primary : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .disabled(d.running)
                            .help("Toggle extended chain-of-thought reasoning")
                        }

                        Button {
                            d.settings.allowWebSearch.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: d.settings.allowWebSearch ? "globe" : "lock.shield")
                                    .font(.system(size: 10.5))
                                Text(d.settings.allowWebSearch ? "Web" : "Offline")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(d.settings.allowWebSearch ? Color.clear : CodexTheme.elevatedBg, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(d.settings.allowWebSearch ? Color.secondary : Color.green)
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .disabled(d.running)
                        .help(d.settings.allowWebSearch ? "Live Browser & Web Research enabled (click for strict Air-Gapped Offline)" : "Strict Air-Gapped Offline mode (click to enable Live Browser & Web)")
                    }

                    Spacer(minLength: 4)

                    Button {
                        voice.stop()
                        speaker.stop()
                        liveVoice.toggle { spoken in
                            d.prompt = spoken
                            d.send()
                        }
                    } label: {
                        Image(systemName: liveVoice.isActive ? "waveform.circle.fill" : "waveform.circle")
                            .font(.system(size: 14))
                            .foregroundStyle(liveVoice.isActive ? .blue : .secondary)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .disabled(d.compareRunning)
                    .help(liveVoice.isActive ? "Stop hands-free Live Voice Chat" : "Start hands-free Live Voice Chat")

                    Button {
                        liveVoice.stop()
                        voice.toggle(currentText: d.prompt) { updated in
                            d.prompt = updated
                        }
                    } label: {
                        Image(systemName: voice.isListening ? "mic.fill" : "mic")
                            .font(.system(size: 13))
                            .foregroundStyle(voice.isListening ? .red : .secondary)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .disabled(d.running || d.compareRunning)
                    .help(voice.isListening ? "Stop voice dictation" : "Voice dictation")

                    if d.running || d.compareRunning {
                        Button {
                            if d.compareRunning { d.clearCompare() }
                            else { d.cancelCurrentJob() }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(CodexTheme.primaryActionBg)
                                    .frame(width: 28, height: 28)
                                RoundedRectangle(cornerRadius: 2.5)
                                    .fill(CodexTheme.primaryActionFg)
                                    .frame(width: 9, height: 9)
                            }
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .help("Stop generating")
                    } else {
                        let canSend = !d.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Button {
                            submitComposer()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(canSend ? CodexTheme.primaryActionBg : CodexTheme.elevatedBg)
                                    .frame(width: 28, height: 28)
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(canSend ? CodexTheme.primaryActionFg : Color.secondary.opacity(0.55))
                            }
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSend)
                        .help(d.settings.sendOnReturn ? "Send (Return)" : "Send (⌘Return)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 9)
            .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(CodexTheme.border, lineWidth: 1))

            // Signature Codex Single-Line Context Footer Strip beneath Composer
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Button {
                        if d.activeWorkspaceURL != nil {
                            filePickerSearch = ""
                            showFilePickerPopover.toggle()
                        } else {
                            d.selectWorkspaceFolder()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: d.activeWorkspaceURL != nil ? "folder" : "desktopcomputer")
                                .font(.system(size: 10))
                            Text(d.activeChat?.workspaceName ?? "Local")
                                .lineLimit(1)
                            if d.activeWorkspaceURL != nil, let br = d.workspaceBranch, !isCompactWidth {
                                Text("(\(br))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .popover(isPresented: $showFilePickerPopover, arrowEdge: .top) {
                        workspaceFilePickerPopover
                    }
                    .help(d.activeWorkspaceURL != nil ? "Browse workspace files" : "Open project folder (⌘O)")

                    if d.activeWorkspaceURL != nil {
                        Button {
                            d.setWorkspace(nil)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Detach project folder from this thread")
                    }
                }

                if !isEverydayMode {
                    Button {
                        d.settings.autoApproveEdits.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: d.settings.autoApproveEdits ? "checkmark.shield" : "shield")
                                .font(.system(size: 10))
                            Text(d.settings.autoApproveEdits ? "Auto-approve" : "Ask before edits")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(d.settings.autoApproveEdits ? Color.primary : Color.secondary)
                    .help("Toggle whether file edits ask for confirmation first")
                }

                Spacer(minLength: 4)

                // Live Context Fill Meter + 1-Click Compact when filling up
                let ctx = d.activeContextUsage
                if !isCompactWidth && (d.activeChat?.messages.count ?? 0) > 0 {
                    let pct = Int((ctx.ratio * 100).rounded())
                    let meterColor: Color = ctx.ratio >= 0.80 ? .orange : .secondary
                    HStack(spacing: 4) {
                        Text("\(String(format: "%.1f", Double(ctx.usedTokens) / 1000.0))K/\(ctx.maxTokens / 1000)K")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(meterColor)
                        if ctx.ratio >= 0.65 && !d.running && (d.activeChat?.messages.count ?? 0) >= 4 {
                            Button("Compact") {
                                d.compactCurrentChat()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .help("Estimated context usage (\(pct)% of \(ctx.maxTokens) tokens)")
                }

                Button {
                    d.modelManagerTab = d.isUsingCloudModel ? .freeOnline : .offline
                    d.showModelManager = true
                    Task { await d.refreshModels() }
                } label: {
                    let tier = d.activePrivacyTier
                    let dotColor: Color = tier == .privateOnDevice ? .green : (tier == .cloudMayLog ? .orange : .blue)
                    HStack(spacing: 5) {
                        Circle().fill(dotColor).frame(width: 6, height: 6)
                        if !isCompactWidth {
                            Text(tier.shortLabel)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(d.activePrivacyTier.explanation)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, isCompactWidth ? 10 : 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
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
                Image(systemName: "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                if let img = AttachmentImageCache.shared.image(for: att) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: "paperclip")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
        if let bench = d.modelBenchmarks[model.name] { tags.append(bench.compactBadge) }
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
            .buttonStyle(.bordered)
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
@MainActor final class LambDaAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = LambDaServicesProvider.shared
        NSUpdateDynamicServices()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == "lambda" {
                LambDaServicesProvider.shared.handleIncomingURL(url)
            } else if url.isFileURL {
                NSApp.activate(ignoringOtherApps: true)
                Desk.shared.handleDroppedOrPickedURL(url)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Desk.shared.cleanupBeforeQuit()
    }
}

@main struct LambDaApp: App {
    @NSApplicationDelegateAdaptor(LambDaAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("LambDa", id: "main") {
            Main()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1380, height: 840)
        .windowResizability(.contentMinSize)

        MenuBarExtra("LambDa", systemImage: "sparkles.rectangle.stack") {
            QuickAskView(desk: Desk.shared)
        }
        .menuBarExtraStyle(.window)
    }
}
#endif
