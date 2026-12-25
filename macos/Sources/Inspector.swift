import SwiftUI
import AppKit
import WebKit

// MARK: - Offline Sandboxed HTML/SVG Previewer

struct OfflineHTMLPreview: NSViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML: String = ""

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            // Keep preview 100% offline: allow only initial about:blank HTML load
            if let url = navigationAction.request.url, url.scheme == "about" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}

// MARK: - Right Pane: Output, Changes, Files & Activity Workbench

struct InspectorPane: View {
    @ObservedObject var desk: Desk
    @ObservedObject var browser: AgentBrowserController

    init(desk: Desk) {
        self.desk = desk
        self.browser = desk.browser
    }
    @State private var fileFilter = ""
    @State private var selectedGitPath: String? = nil
    @State private var previewMode = false
    @State private var copiedID: String? = nil
    @State private var pendingApply: (path: String, code: String)? = nil
    @State private var appliedBanner: String? = nil
    @State private var editingWorkspaceFile = false
    @State private var editorBuffer = ""
    @State private var editorPath = ""
    @State private var editorSelection = ""
    @State private var editorSelRange: (Int, Int)? = nil
    @State private var savedFlash = false
    @State private var pendingSwitchPath: String? = nil
    @State private var showAgentLogInActivity = false

    var body: some View {
        let artifactCount = desk.currentChatArtifacts.count
        let activityCount = desk.currentChatAllToolActivities.count
        let isEveryday = desk.settings.experienceMode == .everyday
        return VStack(spacing: 0) {
            // Unified 44pt Codex Right-Pane Tab Strip — hides coding tabs in Everyday Mode for serene simplicity!
            HStack(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) {
                        tabButton(.browser, icon: "safari", badge: browserAttentionBadge, compact: false)
                        tabButton(.canvas, icon: "doc.richtext", badge: 0, compact: false)
                        tabButton(.output, icon: "doc.text", badge: artifactCount, compact: false)
                        if !isEveryday {
                            tabButton(.changes, icon: "plusminus", badge: desk.gitChanges.count, compact: false)
                            tabButton(.files, icon: "folder", badge: desk.workspaceFiles.count, compact: false)
                            tabButton(.terminal, icon: "terminal", badge: activityCount, compact: false)
                        }
                        Spacer(minLength: 0)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            tabButton(.browser, icon: "safari", badge: browserAttentionBadge, compact: true)
                            tabButton(.canvas, icon: "doc.richtext", badge: 0, compact: true)
                            tabButton(.output, icon: "doc.text", badge: artifactCount, compact: true)
                            if !isEveryday {
                                tabButton(.changes, icon: "plusminus", badge: desk.gitChanges.count, compact: true)
                                tabButton(.files, icon: "folder", badge: desk.workspaceFiles.count, compact: true)
                                tabButton(.terminal, icon: "terminal", badge: activityCount, compact: true)
                            }
                        }
                    }
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        desk.settings.showRightPane = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Hide right pane (⌘\\)")
            }
            .padding(.horizontal, 10)
            .frame(height: CodexTheme.headerHeight)
            .background(CodexTheme.inspectorBg)

            Divider().opacity(0.6)

            // Active Tab Content
            Group {
                switch desk.inspectorTab {
                case .browser:
                    AgentBrowserPaneView(
                        browser: desk.browser,
                        onAttachScreenshot: { data, name in
                            desk.attachScreenshotData(data, name: name)
                        },
                        onStopAgent: {
                            desk.cancelCurrentJob()
                        }
                    )
                case .canvas:
                    WritingCanvasView(desk: desk)
                case .output:
                    outputTabView
                case .changes:
                    changesTabView
                case .files:
                    filesTabView
                case .terminal:
                    activityTabView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(CodexTheme.inspectorBg)
        .alert(
            "Write code to \(pendingApply?.path ?? "")?",
            isPresented: Binding(get: { pendingApply != nil }, set: { if !$0 { pendingApply = nil } })
        ) {
            Button("Apply to Workspace") {
                if let item = pendingApply {
                    applyCodeToWorkspace(path: item.path, code: item.code)
                }
                pendingApply = nil
            }
            Button("Cancel", role: .cancel) { pendingApply = nil }
        } message: {
            Text("This writes the generated code into your active project folder and updates the Changes diff view.")
        }
        .alert(
            "Save changes to \(editorPath)?",
            isPresented: Binding(get: { pendingSwitchPath != nil }, set: { if !$0 { pendingSwitchPath = nil } })
        ) {
            Button("Save & Switch") {
                desk.saveEditedWorkspaceFile(relativePath: editorPath, content: editorBuffer)
                if let next = pendingSwitchPath {
                    pendingSwitchPath = nil
                    desk.openWorkspaceFilePreview(next)
                }
            }
            Button("Discard Changes", role: .destructive) {
                if let next = pendingSwitchPath {
                    pendingSwitchPath = nil
                    editorBuffer = desk.previewedWorkspaceFile?.content ?? ""
                    desk.openWorkspaceFilePreview(next)
                }
            }
            Button("Cancel", role: .cancel) { pendingSwitchPath = nil }
        } message: {
            Text("You have unsaved edits in \(editorPath).")
        }
        .onChange(of: desk.selectedArtifactID) {
            previewMode = false
        }
    }

    private var browserAttentionBadge: Int {
        if browser.waitingForUserMessage != nil || browser.pendingAction != nil { return 1 }
        return 0
    }

    private func tabButton(_ tab: InspectorTab, icon: String, badge: Int, compact: Bool) -> some View {
        let active = desk.inspectorTab == tab
        return Button {
            desk.inspectorTab = tab
            if tab == .changes || tab == .files {
                Task { await desk.refreshWorkspaceState() }
            }
        } label: {
            HStack(spacing: compact ? 3.5 : 5) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                Text(tab.rawValue)
                    .font(.system(size: compact ? 11 : 12, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            (tab == .browser && badge > 0) ? Color.orange.opacity(0.22) : CodexTheme.subtleHover,
                            in: Capsule()
                        )
                        .foregroundStyle((tab == .browser && badge > 0) ? Color.orange : Color.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, compact ? 5.5 : 7.5)
            .padding(.vertical, 5)
            .background(active ? CodexTheme.elevatedBg : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .foregroundStyle(active ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 1. Output & Artifacts Tab

    @ViewBuilder
    private var outputTabView: some View {
        let artifacts = desk.currentChatArtifacts
        if artifacts.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Output & Research")
                    .font(.system(size: 15, weight: .semibold))
                Text("Web research results, browser snapshots, generated code blocks, live file diffs, HTML/SVG previews, and command outputs appear here.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 270)
                HStack(spacing: 8) {
                    Button {
                        desk.inspectorTab = .browser
                    } label: {
                        Label("Open Browser", systemImage: "safari")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(CodexTheme.primaryActionBg, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(CodexTheme.primaryActionFg)
                    }
                    .buttonStyle(.plain)

                    if desk.activeWorkspaceURL == nil {
                        Button {
                            desk.selectWorkspaceFolder()
                        } label: {
                            Label("Open Folder", systemImage: "folder")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(CodexTheme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let selected = artifacts.first(where: { $0.id == desk.selectedArtifactID }) ?? artifacts.last!
            VStack(spacing: 0) {
                // Artifact Selector Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(artifacts.reversed()) { art in
                            let isSel = art.id == selected.id
                            Button {
                                desk.selectedArtifactID = art.id
                                previewMode = false
                            } label: {
                                HStack(spacing: 5) {
                                    artifactIcon(for: art.kind)
                                        .font(.system(size: 10.5))
                                    Text(art.title)
                                        .font(.system(size: 11.5, weight: isSel ? .semibold : .regular))
                                        .lineLimit(1)
                                    Text(art.badge)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(badgeColor(for: art.kind).opacity(0.16), in: Capsule())
                                        .foregroundStyle(badgeColor(for: art.kind))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    isSel ? CodexTheme.elevatedBg : CodexTheme.cardBg,
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(isSel ? Color.primary.opacity(0.22) : CodexTheme.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .background(Color.primary.opacity(0.025))

                Divider()

                // Artifact Detail Viewer
                artifactDetailView(selected)
            }
        }
    }

    @ViewBuilder
    private func artifactDetailView(_ art: OutputArtifact) -> some View {
        switch art.kind {
        case .code(let language, let code, let filename):
            let canPreview = ["html", "htm", "svg", "markdown", "md"].contains(language.lowercased())
            let canRun = WorkspaceTools.isRunnableLanguage(language)
            let isRunningThis = desk.runningArtifactID == art.id
            let runResult = desk.codeRunResults[art.id]
            let lineCount = code.split(separator: "\n", omittingEmptySubsequences: false).count
            VStack(spacing: 0) {
                // Clean 2-row responsive header so action buttons NEVER get cut off!
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(filename ?? art.title)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text("\(language.isEmpty ? "text" : language) · \(lineCount) lines")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if canPreview {
                                Picker("", selection: $previewMode) {
                                    Text("Code").tag(false)
                                    Text("Preview").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 118)
                            }
                            if canRun {
                                Button {
                                    desk.runCodeArtifact(id: art.id, code: code, language: language)
                                } label: {
                                    if isRunningThis {
                                        CalmSpinner(size: 11).frame(width: 42)
                                    } else {
                                        Label("Run", systemImage: "play.fill")
                                            .font(.system(size: 11.5))
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .controlSize(.small)
                                .disabled(desk.runningArtifactID != nil)
                                .help("Execute this \(language) snippet locally")
                            }
                            Button {
                                copyText(code, id: art.id)
                            } label: {
                                Label(copiedID == art.id ? "Copied" : "Copy", systemImage: copiedID == art.id ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11.5))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if let filename, !filename.isEmpty, desk.activeWorkspaceURL != nil {
                                Button {
                                    pendingApply = (path: filename, code: code)
                                } label: {
                                    Label(appliedBanner == filename ? "Applied" : "Apply", systemImage: appliedBanner == filename ? "checkmark.circle.fill" : "arrow.down.doc")
                                        .font(.system(size: 11.5))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.blue)
                                .controlSize(.small)
                                .help("Write directly to \(filename) in your active workspace")
                            }

                            Button {
                                saveCodePanel(code: code, suggestedName: filename ?? defaultFilename(for: language))
                            } label: {
                                Label("Save", systemImage: "square.and.arrow.down")
                                    .font(.system(size: 11.5))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))

                Divider()

                if previewMode && canPreview {
                    if language.lowercased() == "markdown" || language.lowercased() == "md" {
                        ScrollView {
                            MarkdownView(text: code)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        let wrapped = language.lowercased() == "svg"
                            ? "<!doctype html><html><body style='margin:0;display:flex;align-items:center;justify-content:center;min-height:100vh;background:#111;'>\(code)</body></html>"
                            : code
                        OfflineHTMLPreview(html: wrapped)
                    }
                } else {
                    NumberedCodeView(code: code, language: language)
                }

                if let runResult {
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: runResult.exitCode == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(runResult.exitCode == 0 ? .green : .red)
                                .font(.caption)
                            Text(runResult.exitCode == 0 ? "Output (Exit 0)" : "Error (Exit \(runResult.exitCode))")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(runResult.exitCode == 0 ? .green : .red)
                            Text(String(format: "%.2fs", runResult.durationSeconds))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if runResult.exitCode != 0 && !desk.running {
                                Button {
                                    desk.sendErrorFixToChat(language: language, code: code, errorOutput: runResult.output)
                                } label: {
                                    Label("Fix Error with AI", systemImage: "wrench.and.screwdriver.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .controlSize(.mini)
                            }
                            Button {
                                desk.codeRunResults[art.id] = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(runResult.exitCode == 0 ? Color.green.opacity(0.08) : Color.red.opacity(0.09))

                        ScrollView([.vertical, .horizontal]) {
                            Text(verbatim: runResult.output)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 165)
                        .background(Color(nsColor: .textBackgroundColor).opacity(0.85))
                    }
                }
            }

        case .diff(let path, let unifiedDiff, let added, let removed, let toolID, let status):
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(path)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text("+\(added)").foregroundStyle(.green)
                            Text("-\(removed)").foregroundStyle(.red)
                            Text("· \(statusLabel(status))").foregroundStyle(.secondary)
                        }
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    Spacer()
                    if status == .completed && desk.activeWorkspaceURL != nil {
                        Button(role: .destructive) {
                            desk.revertToolEdit(toolID: toolID)
                        } label: {
                            Label("Revert", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button {
                        copyText(unifiedDiff, id: art.id)
                    } label: {
                        Label(copiedID == art.id ? "Copied" : "Copy", systemImage: copiedID == art.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))

                Divider()

                UnifiedDiffView(diff: unifiedDiff)
            }

        case .command(let command, let output, let exitCode, let duration, _, let status):
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("$ \(command)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .lineLimit(2)
                        HStack(spacing: 8) {
                            if let code = exitCode {
                                Text(code == 0 ? "Exit 0" : "Exit \(code)")
                                    .foregroundStyle(code == 0 ? .green : .red)
                            } else {
                                Text(statusLabel(status))
                                    .foregroundStyle(.secondary)
                            }
                            if let dur = duration {
                                Text(String(format: "%.2fs", dur))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                    }
                    Spacer()
                    Button {
                        copyText(output, id: art.id)
                    } label: {
                        Label(copiedID == art.id ? "Copied" : "Copy", systemImage: copiedID == art.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))

                Divider()

                ScrollView([.vertical, .horizontal]) {
                    Text(verbatim: output.isEmpty ? (status == .running ? "Running…" : "(waiting)") : output)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .textSelection(.enabled)
                }
            }

        case .research(let query, let output, let sources, _, let status):
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(art.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(2)
                        if !query.isEmpty && query != "{}" {
                            Text(query)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button {
                        desk.inspectorTab = .browser
                    } label: {
                        Label("Browser", systemImage: "safari")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        copyText(output, id: art.id)
                    } label: {
                        Label(copiedID == art.id ? "Copied" : "Copy", systemImage: copiedID == art.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))

                if !sources.isEmpty {
                    Divider()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(sources.enumerated()), id: \.offset) { idx, src in
                                Button {
                                    desk.openURLInBrowser(src.url)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("[\(idx + 1)]").fontWeight(.semibold).foregroundStyle(.secondary)
                                        Text(src.title.isEmpty ? (src.url.host() ?? src.url.absoluteString) : src.title)
                                            .lineLimit(1)
                                            .frame(maxWidth: 180)
                                    }
                                    .font(.system(size: 11))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(CodexTheme.cardBg, in: Capsule())
                                    .overlay(Capsule().stroke(CodexTheme.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .help("Open \(src.url.absoluteString) in LambDa Browser")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                }

                Divider()

                ScrollView {
                    SelectableRichTextView(
                        attributedText: MarkdownAttributedBuilder.buildPlainUserText(
                            output.isEmpty ? (status == .running ? "Searching & inspecting live sources…" : "(no text captured)") : output,
                            fontSize: 12.5
                        ),
                        signature: output.hashValue ^ art.id.hashValue,
                        wrapsLines: true,
                        onOpenLink: { desk.openURLInBrowser($0) }
                    )
                    .padding(12)
                }
            }
        }
    }

    // MARK: - 2. Workspace Changes (Git Diff) Tab

    @ViewBuilder
    private var changesTabView: some View {
        if let root = desk.activeWorkspaceURL {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Label(root.lastPathComponent, systemImage: "folder")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let branch = desk.workspaceBranch {
                        Text(branch)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    Spacer()
                    if desk.activeChat?.worktreeBasePath == nil {
                        Button {
                            desk.startIsolatedWorktreeThread()
                        } label: {
                            Label("Worktree", systemImage: "arrow.triangle.branch")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Start an isolated git worktree branch for parallel coding")
                    } else {
                        Button("Remove Worktree", role: .destructive) {
                            desk.removeCurrentWorktree()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    if desk.githubAvailable && !desk.running {
                        Button("PR") {
                            desk.askToCreateGitHubPR()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Draft & create a GitHub Pull Request")
                    }
                    if !desk.gitChanges.isEmpty && !desk.running {
                        Button("Review") {
                            desk.prompt = "Inspect the current git diff in this workspace and review every change for bugs or edge cases."
                            desk.send()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button {
                        Task { await desk.refreshWorkspaceState() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .help("Refresh git status & GitHub PRs")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // GitHub PRs & CI Runs Strip (when gh CLI is authenticated in this repo)
                if desk.githubAvailable && (!desk.githubPRs.isEmpty || !desk.githubRuns.isEmpty) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(desk.githubPRs) { pr in
                                Button {
                                    desk.reviewGitHubPR(pr)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.triangle.pull").font(.caption2).foregroundStyle(.purple)
                                        Text("PR #\(pr.number): \(pr.title.prefix(26))")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Color.purple.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("Inspect & review PR #\(pr.number) comments in chat")
                            }
                            ForEach(desk.githubRuns) { run in
                                let failed = run.conclusion.lowercased() == "failure"
                                Button {
                                    if failed { desk.diagnoseFailedCIRun(run) }
                                    else if let u = URL(string: run.url) { desk.openURLInBrowser(u) }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(failed ? .red : .green)
                                        Text("CI: \(run.name.prefix(22))")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background((failed ? Color.red : Color.green).opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(failed ? "Fetch failing CI logs and diagnose in chat" : "Open CI run in Browser")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 7)
                    }
                }

                Divider()

                if desk.gitChanges.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Working tree clean")
                            .font(.headline)
                        Text("Edits made by LambDa or in your editor will show up here with live unified diffs.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 240)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VSplitView {
                        List(desk.gitChanges, selection: $selectedGitPath) { item in
                            HStack(spacing: 8) {
                                Text(item.statusCode.trimmingCharacters(in: .whitespaces))
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .frame(width: 22)
                                    .foregroundStyle(item.statusCode.contains("?") ? .green : .orange)
                                Text(item.path)
                                    .font(.system(size: 12, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                if item.added > 0 {
                                    Text("+\(item.added)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.green)
                                }
                                if item.removed > 0 {
                                    Text("-\(item.removed)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.red)
                                }
                            }
                            .tag(item.path)
                        }
                        .listStyle(.inset)
                        .frame(minHeight: 110, idealHeight: 160)

                        if let chosen = desk.gitChanges.first(where: { $0.path == selectedGitPath }) ?? desk.gitChanges.first {
                            VStack(spacing: 0) {
                                HStack {
                                    Text(chosen.path)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Attach") {
                                        desk.attachWorkspaceFile(chosen.path)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.04))
                                Divider()
                                HunkInteractiveDiffView(
                                    rawDiff: chosen.diff,
                                    canStageOrRevert: !chosen.statusCode.contains("?"),
                                    onStageHunk: { patch in desk.stageSingleDiffHunk(patch: patch) },
                                    onRevertHunk: { patch in desk.revertSingleDiffHunk(patch: patch) }
                                )
                            }
                            .frame(minHeight: 160)
                        }
                    }
                }
            }
        } else {
            emptyWorkspacePrompt
        }
    }

    // MARK: - 3. Workspace Files Browser Tab

    @ViewBuilder
    private var filesTabView: some View {
        if desk.activeWorkspaceURL != nil {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption)
                    TextField("Filter workspace files…", text: $fileFilter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if let map = desk.repoMap, !map.symbols.isEmpty {
                        Text("\(map.symbols.count) symbols")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .help("Indexed workspace Repo Map symbols")
                    }
                    if let rules = desk.projectRules {
                        Button {
                            desk.openWorkspaceFilePreview(rules.filename)
                        } label: {
                            Label(rules.filename, systemImage: "book.closed")
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CodexTheme.elevatedBg, in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Auto-loaded project rules active in system prompt")
                    }
                    if !fileFilter.isEmpty {
                        Button { fileFilter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.04))

                Divider()

                let filtered = fileFilter.isEmpty
                    ? desk.workspaceFiles
                    : desk.workspaceFiles.filter { $0.relativePath.localizedCaseInsensitiveContains(fileFilter) }

                VSplitView {
                    List(filtered) { entry in
                        HStack(spacing: 8) {
                            Image(systemName: fileIcon(for: entry.language))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(entry.relativePath)
                                .font(.system(size: 12, design: .monospaced))
                                .lineLimit(1)
                            Spacer()
                            Button {
                                desk.attachWorkspaceFile(entry.relativePath)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Attach to prompt")
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if editingWorkspaceFile,
                               let cur = desk.previewedWorkspaceFile,
                               cur.path != entry.relativePath,
                               editorPath == cur.path,
                               editorBuffer != cur.content {
                                pendingSwitchPath = entry.relativePath
                            } else {
                                desk.openWorkspaceFilePreview(entry.relativePath)
                            }
                        }
                    }
                    .listStyle(.inset)
                    .frame(minHeight: 140)

                    if let preview = desk.previewedWorkspaceFile {
                        let isDirty = editingWorkspaceFile && editorPath == preview.path && editorBuffer != preview.content
                        VStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(preview.path)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if isDirty {
                                        Circle().fill(.orange).frame(width: 6, height: 6).help("Unsaved edits")
                                    }
                                    Spacer(minLength: 4)
                                    Picker("", selection: $editingWorkspaceFile) {
                                        Text("View").tag(false)
                                        Text("Edit").tag(true)
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 92)
                                    .onChange(of: editingWorkspaceFile) {
                                        if editingWorkspaceFile {
                                            editorPath = preview.path
                                            editorBuffer = preview.content
                                        }
                                    }
                                }
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        if editingWorkspaceFile {
                                            Button {
                                                desk.saveEditedWorkspaceFile(relativePath: preview.path, content: editorBuffer)
                                                savedFlash = true
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { savedFlash = false }
                                            } label: {
                                                Label(savedFlash ? "Saved" : "Save", systemImage: savedFlash ? "checkmark" : "square.and.arrow.down")
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .tint(.blue)
                                            .controlSize(.mini)
                                            .disabled(!isDirty)
                                            .keyboardShortcut("s", modifiers: .command)
                                        }
                                        if !editorSelection.isEmpty {
                                            Button("Ask LambDa") {
                                                desk.askAboutSelection(
                                                    filePath: preview.path,
                                                    startLine: editorSelRange?.0,
                                                    endLine: editorSelRange?.1,
                                                    selectedCode: editorSelection
                                                )
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .tint(.blue)
                                            .controlSize(.mini)
                                            .help("Insert selected lines into your chat prompt")
                                        }
                                        Button("+ Attach") {
                                            desk.attachWorkspaceFile(preview.path)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        Button {
                                            copyText(editingWorkspaceFile ? editorBuffer : preview.content, id: preview.path)
                                        } label: {
                                            Label(copiedID == preview.path ? "Copied" : "Copy", systemImage: copiedID == preview.path ? "checkmark" : "doc.on.doc")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.04))
                            .onChange(of: preview.path) {
                                editorPath = preview.path
                                editorBuffer = preview.content
                                editorSelection = ""
                                editorSelRange = nil
                            }
                            Divider()
                            if editingWorkspaceFile {
                                MiniCodeEditorView(
                                    text: $editorBuffer,
                                    onSelectionChange: { sel, range in
                                        editorSelection = sel
                                        editorSelRange = range
                                    },
                                    onAskAI: { sel, range in
                                        desk.askAboutSelection(
                                            filePath: preview.path,
                                            startLine: range?.0,
                                            endLine: range?.1,
                                            selectedCode: sel
                                        )
                                    }
                                )
                            } else {
                                NumberedCodeView(code: preview.content, language: preview.language)
                            }
                        }
                        .frame(minHeight: 200)
                    }
                }
            }
        } else if let preview = desk.previewedWorkspaceFile {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text").foregroundStyle(.secondary).font(.caption)
                    Text(preview.path)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        copyText(preview.content, id: preview.path)
                    } label: {
                        Label(copiedID == preview.path ? "Copied" : "Copy", systemImage: copiedID == preview.path ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.04))
                Divider()
                NumberedCodeView(code: preview.content, language: preview.language)
            }
        } else {
            emptyWorkspacePrompt
        }
    }

    // MARK: - 4. Stateful Terminal & Agent Activity Tab

    private var activityTabView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $showAgentLogInActivity) {
                    Text("Terminal").tag(false)
                    Text("Agent Log (\(desk.currentChatAllToolActivities.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
                Spacer()
                if !showAgentLogInActivity && !desk.terminal.entries.isEmpty {
                    Button("Clear") { desk.terminal.clear() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.03))

            Divider()

            if showAgentLogInActivity {
                let activities = desk.currentChatAllToolActivities
                if activities.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text("No agent tool calls yet")
                            .font(.headline)
                        Text("File reads, symbol lookups, edits, and MCP calls executed by LambDa appear here.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 250)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(activities.reversed()) { item in
                                ToolActivityLogCard(activity: item)
                            }
                        }
                        .padding(10)
                    }
                }
            } else {
                StatefulTerminalPane(terminal: desk.terminal) {
                    Task { await desk.refreshWorkspaceState() }
                }
            }
        }
    }

    private var emptyWorkspacePrompt: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Project Open")
                .font(.system(size: 15, weight: .semibold))
            Text("Open a project folder to browse files, inspect live git diffs, run tests, and make surgical code edits.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 250)
            Button {
                desk.selectWorkspaceFolder()
            } label: {
                Label("Open Project Folder…", systemImage: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(CodexTheme.primaryActionBg, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(CodexTheme.primaryActionFg)
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private func artifactIcon(for kind: OutputArtifactKind) -> Image {
        switch kind {
        case .code: return Image(systemName: "chevron.left.forwardslash.chevron.right")
        case .diff: return Image(systemName: "doc.badge.gearshape")
        case .command: return Image(systemName: "terminal")
        case .research: return Image(systemName: "globe")
        }
    }

    private func badgeColor(for kind: OutputArtifactKind) -> Color {
        switch kind {
        case .code: return .secondary
        case .diff: return .orange
        case .command(_, _, let code, _, _, _):
            if let code { return code == 0 ? .green : .red }
            return .blue
        case .research: return .blue
        }
    }

    private func statusLabel(_ status: ToolStatus) -> String {
        switch status {
        case .pendingApproval: return "Pending approval"
        case .running: return "Running…"
        case .completed: return "Applied"
        case .rejected: return "Rejected"
        case .failed: return "Failed"
        case .reverted: return "Reverted"
        }
    }

    private func fileIcon(for lang: String) -> String {
        switch lang {
        case "swift": return "swift"
        case "markdown": return "doc.richtext"
        case "json", "yaml", "toml": return "curlybraces"
        case "bash": return "terminal"
        default: return "doc.text"
        }
    }

    private func defaultFilename(for language: String) -> String {
        switch language.lowercased() {
        case "swift": return "Snippet.swift"
        case "python", "py": return "script.py"
        case "javascript", "js": return "script.js"
        case "typescript", "ts": return "script.ts"
        case "html": return "index.html"
        case "css": return "styles.css"
        case "json": return "data.json"
        case "bash", "sh", "zsh": return "script.sh"
        case "markdown", "md": return "notes.md"
        case "rust", "rs": return "main.rs"
        case "go": return "main.go"
        case "c": return "main.c"
        case "cpp", "c++": return "main.cpp"
        default: return "output.txt"
        }
    }

    private func copyText(_ text: String, id: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedID == id { copiedID = nil }
        }
    }

    private func saveCodePanel(code: String, suggestedName: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        if let root = desk.activeWorkspaceURL {
            panel.directoryURL = root
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try code.write(to: url, atomically: true, encoding: .utf8)
            Task { await desk.refreshWorkspaceState() }
        } catch {
            desk.problem = "Could not save file: \(error.localizedDescription)"
        }
    }

    private func applyCodeToWorkspace(path: String, code: String) {
        guard let root = desk.activeWorkspaceURL else { return }
        do {
            let target = try WorkspaceTools.resolveSafePath(path, root: root)
            try WorkspaceTools.commitFileWrite(targetURL: target, content: code)
            if desk.previewedWorkspaceFile?.path == path {
                desk.previewedWorkspaceFile = (path: path, content: code, language: WorkspaceTools.languageForPath(path))
                editorBuffer = code
            }
            appliedBanner = path
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                if appliedBanner == path { appliedBanner = nil }
            }
            Task { await desk.refreshWorkspaceState() }
        } catch {
            desk.problem = "Could not apply to \(path): \(error.localizedDescription)"
        }
    }
}

// MARK: - Supporting Inspector Views

struct NumberedCodeView: View {
    let code: String
    let language: String

    var body: some View {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        let gutter = (1...max(1, lines.count)).map(String.init).joined(separator: "\n")
        GeometryReader { geo in
            ScrollView([.vertical, .horizontal]) {
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: gutter)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3.5)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 28, alignment: .trailing)
                        .padding(.vertical, 12)
                        .padding(.leading, 10)

                    Text(SyntaxHighlighter.highlight(code, language: language))
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3.5)
                        .textSelection(.enabled)
                        .padding(.vertical, 12)
                        .padding(.trailing, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.65))
    }
}

struct UnifiedDiffView: View {
    let diff: String

    var body: some View {
        let lines = diff.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        GeometryReader { geo in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line.isEmpty ? " " : line)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(lineColor(line))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 1.5)
                            .frame(minWidth: geo.size.width, alignment: .leading)
                            .background(lineBackground(line))
                    }
                }
                .padding(.vertical, 8)
                .textSelection(.enabled)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.7))
    }

    private func lineColor(_ line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .secondary }
        if line.hasPrefix("@@") { return .cyan }
        if line.hasPrefix("+") { return .green }
        if line.hasPrefix("-") { return .red }
        return .primary
    }

    private func lineBackground(_ line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .clear }
        if line.hasPrefix("@@") { return Color.cyan.opacity(0.08) }
        if line.hasPrefix("+") { return Color.green.opacity(0.11) }
        if line.hasPrefix("-") { return Color.red.opacity(0.11) }
        return .clear
    }
}

struct ToolActivityLogCard: View {
    let activity: ToolActivity
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    statusIcon
                    Text(activity.summary)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    Spacer()
                    if let dur = activity.durationSeconds {
                        Text(String(format: "%.1fs", dur))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if expanded && !activity.output.isEmpty {
                ScrollView(.horizontal) {
                    Text(verbatim: String(activity.output.prefix(4000)))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch activity.status {
        case .running:
            CalmSpinner(size: 11)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
        case .failed, .rejected:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.caption)
        case .pendingApproval:
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange).font(.caption)
        case .reverted:
            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.secondary).font(.caption)
        }
    }
}

// MARK: - Editable Mini-IDE NSTextView with Selection & "Ask AI About Selection"

struct MiniCodeEditorView: NSViewRepresentable {
    @Binding var text: String
    var onSelectionChange: ((String, (Int, Int)?) -> Void)? = nil
    var onAskAI: ((String, (Int, Int)?) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false

        let tv = AskAICodeTextView()
        tv.askAIHandler = { [weak coord = context.coordinator] sel, range in
            coord?.parent.onAskAI?(sel, range)
        }
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 8, height: 10)
        tv.backgroundColor = NSColor.textBackgroundColor
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.string = text

        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            let safeLoc = min(sel.location, (text as NSString).length)
            tv.setSelectedRange(NSRange(location: safeLoc, length: 0))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MiniCodeEditorView
        init(_ parent: MiniCodeEditorView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? AskAICodeTextView else { return }
            let (sel, lines) = tv.currentSelectionWithLines()
            parent.onSelectionChange?(sel, lines)
        }
    }
}

final class AskAICodeTextView: NSTextView {
    var askAIHandler: ((String, (Int, Int)?) -> Void)?

    func currentSelectionWithLines() -> (String, (Int, Int)?) {
        let r = selectedRange()
        let ns = string as NSString
        guard r.length > 0, NSMaxRange(r) <= ns.length else { return ("", nil) }
        let selected = ns.substring(with: r)
        let prefix = ns.substring(to: r.location)
        let startLine = prefix.filter { $0 == "\n" }.count + 1
        let endLine = startLine + selected.filter { $0 == "\n" }.count
        return (selected, (startLine, endLine))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event) ?? NSMenu()
        let (sel, _) = currentSelectionWithLines()
        if !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let item = NSMenuItem(title: "Ask LambDa About Selection", action: #selector(triggerAskAI), keyEquivalent: "")
            item.target = self
            base.insertItem(item, at: 0)
            base.insertItem(.separator(), at: 1)
        }
        return base
    }

    @objc private func triggerAskAI() {
        let (sel, lines) = currentSelectionWithLines()
        guard !sel.isEmpty else { return }
        askAIHandler?(sel, lines)
    }
}

// MARK: - Stateful Terminal View (Persistent cwd, ANSI colors, ↑/↓ history, Ctrl+C Stop)

struct StatefulTerminalPane: View {
    @ObservedObject var terminal: StatefulTerminal
    var onCommandComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if terminal.entries.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Local Terminal")
                                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Text("Supports persistent `cd`, ANSI colors, ↑/↓ command history, and Ctrl+C interrupt.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                        }
                        ForEach(terminal.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(entry.cwdDisplay)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text("$ \(entry.command)")
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .textSelection(.enabled)
                                    Spacer()
                                    if entry.running {
                                        CalmSpinner(size: 11)
                                    } else if let code = entry.exitCode {
                                        Text(code == 0 ? "0" : "exit \(code)")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background((code == 0 ? Color.green : Color.red).opacity(0.15), in: Capsule())
                                            .foregroundStyle(code == 0 ? .green : .red)
                                    }
                                }
                                if !entry.output.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: true) {
                                        Text(ANSIRenderer.render(entry.output))
                                            .lineSpacing(2)
                                            .textSelection(.enabled)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(nsColor: .textBackgroundColor).opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .id(entry.id)
                        }
                        Color.clear.frame(height: 2).id("term_end")
                    }
                    .padding(10)
                }
                .onChange(of: terminal.entries.count) {
                    proxy.scrollTo("term_end", anchor: .bottom)
                }
                .onChange(of: terminal.entries.last?.output.count ?? 0) {
                    proxy.scrollTo("term_end", anchor: .bottom)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text(terminal.shortCWD)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)

                HStack(spacing: 6) {
                    Text("$")
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("Enter command (↑/↓ history, cd persists)…", text: $terminal.input)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .disabled(terminal.running)
                        .onSubmit {
                            terminal.runCurrentInput(onFinish: onCommandComplete)
                        }
                        .onKeyPress(.upArrow, phases: .down) { _ in
                            terminal.historyUp()
                            return .handled
                        }
                        .onKeyPress(.downArrow, phases: .down) { _ in
                            terminal.historyDown()
                            return .handled
                        }

                    if terminal.running {
                        Button("Stop") { terminal.interrupt() }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.small)
                    } else {
                        Button("Run") {
                            terminal.runCurrentInput(onFinish: onCommandComplete)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(terminal.input.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04))
        }
    }
}


// MARK: - Hunk-by-Hunk Interactive Diff Review (Stage or Revert Individual Hunks!)

struct HunkInteractiveDiffView: View {
    let rawDiff: String
    let canStageOrRevert: Bool
    var onStageHunk: ((String) -> Void)? = nil
    var onRevertHunk: ((String) -> Void)? = nil

    var body: some View {
        let parsed = DiffHunkParser.parse(rawDiff)
        if parsed.hunks.isEmpty || !canStageOrRevert {
            UnifiedDiffView(diff: rawDiff)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(parsed.hunks) { hunk in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                Text(hunk.header)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                if hunk.addedCount > 0 {
                                    Text("+\(hunk.addedCount)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.green)
                                }
                                if hunk.removedCount > 0 {
                                    Text("-\(hunk.removedCount)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.red)
                                }
                                Button("Stage") {
                                    onStageHunk?(parsed.patchForSingleHunk(hunk))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Stage only this hunk (git apply --cached)")

                                Button("Revert", role: .destructive) {
                                    onRevertHunk?(parsed.patchForSingleHunk(hunk))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Revert only this hunk from the file")
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(CodexTheme.subtleHover)

                            Divider().opacity(0.5)

                            ScrollView(.horizontal, showsIndicators: false) {
                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                                        let isAdd = line.hasPrefix("+")
                                        let isRem = line.hasPrefix("-")
                                        Text(verbatim: line)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(isAdd ? Color.green : (isRem ? Color.red : Color.primary.opacity(0.82)))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 1)
                                            .background(isAdd ? Color.green.opacity(0.11) : (isRem ? Color.red.opacity(0.11) : Color.clear))
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(CodexTheme.border, lineWidth: 1))
                    }
                }
                .padding(10)
            }
        }
    }
}
