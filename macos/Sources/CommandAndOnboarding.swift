import SwiftUI
import AppKit

// MARK: - 1. Friendly 20-Second First-Run Onboarding Wizard (Great for Family & Non-Tech Users!)

struct OnboardingWizardSheet: View {
    @ObservedObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0

    var body: some View {
        VStack(spacing: 0) {
            // Warm Header
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(CodexTheme.cardBg)
                        .frame(width: 56, height: 56)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(CodexTheme.border, lineWidth: 1))
                    Text("λ")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                }
                Text(step == 0 ? "Welcome to LambDa" : "Pick Your Free AI Brain")
                    .font(.system(size: 21, weight: .semibold))
                Text(step == 0
                     ? "Private AI for everyday life, drawing, writing, browsing, and coding."
                     : "100% free — stay completely private on your Mac or connect free online models anytime.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .padding(.top, 24)
            .padding(.horizontal, 24)
            .padding(.bottom, 18)

            Divider().opacity(0.6)

            if step == 0 {
                VStack(spacing: 12) {
                    Text("How will you use LambDa most?")
                        .font(.system(size: 13.5, weight: .semibold))
                        .padding(.top, 8)

                    HStack(spacing: 12) {
                        modeCard(
                            title: "Everyday & Family",
                            subtitle: "Calm, clutter-free chat for writing emails, drawing pictures, voice chat, Calendar/Reminders, PDFs, and web tasks.",
                            icon: "sparkles",
                            selected: desk.settings.experienceMode == .everyday
                        ) {
                            desk.settings.experienceMode = .everyday
                            desk.settings.persona = .everyday
                            desk.inspectorTab = .browser
                        }

                        modeCard(
                            title: "Coding & Building",
                            subtitle: "Full Codex 3-pane workstation with Git Diffs, Worktrees, Mini-IDE, Terminal, Repo Map, and MCP tools.",
                            icon: "hammer.fill",
                            selected: desk.settings.experienceMode == .code
                        ) {
                            desk.settings.experienceMode = .code
                            desk.settings.codingMode = .agent
                            desk.settings.persona = .codingAgent
                        }
                    }
                    .padding(.horizontal, 20)

                    Text("You can switch between Everyday and Code anytime in Settings.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 14)
            } else {
                VStack(spacing: 10) {
                    if desk.appleOnDeviceAvailability.isAvailable {
                        brainOptionRow(
                            title: "Apple On-Device Intelligence",
                            badge: "100% Private · Built-In",
                            badgeColor: .green,
                            subtitle: "Zero downloads, zero internet needed, stays inside Apple hardware.",
                            active: desk.isUsingAppleOnDevice
                        ) {
                            desk.selectedModel = AppleOnDeviceEngine.modelID
                        }
                    }

                    brainOptionRow(
                        title: desk.ollamaOnline && !desk.installedModels.isEmpty
                            ? "Local Offline Models (\(desk.installedModels.count) Ready)"
                            : "Local Offline AI (Ollama)",
                        badge: "100% Private · Offline",
                        badgeColor: .green,
                        subtitle: desk.ollamaOnline && !desk.installedModels.isEmpty
                            ? "Ready now on your Mac with Smart Auto routing."
                            : "Install Ollama in 1 click to run Gemma 4 & Qwen privately on your Mac.",
                        active: !desk.isUsingCloudModel && !desk.isUsingAppleOnDevice && desk.ollamaOnline && !desk.installedModels.isEmpty
                    ) {
                        if desk.ollamaOnline && !desk.installedModels.isEmpty {
                            desk.selectedModel = SmartModelRouter.autoModelID
                        } else {
                            desk.settings.hasCompletedOnboarding = true
                            dismiss()
                            desk.modelManagerTab = .offline
                            desk.showModelManager = true
                        }
                    }

                    brainOptionRow(
                        title: "Free Online AI (Gemini, OpenRouter, Groq)",
                        badge: "Free · 30-Sec Setup",
                        badgeColor: .blue,
                        subtitle: "Zero local disk space needed — works on any Mac immediately with a free key.",
                        active: desk.isUsingCloudModel
                    ) {
                        desk.settings.hasCompletedOnboarding = true
                        dismiss()
                        desk.modelManagerTab = .freeOnline
                        desk.showModelManager = true
                    }
                }
                .padding(20)
            }

            Spacer(minLength: 8)
            Divider().opacity(0.6)

            HStack {
                if step == 1 {
                    Button("Back") { step = 0 }
                        .buttonStyle(.bordered)
                } else {
                    Button("Skip") {
                        desk.settings.hasCompletedOnboarding = true
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if step == 0 {
                    Button("Continue →") { step = 1 }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                } else {
                    Button("Start Using LambDa") {
                        desk.settings.hasCompletedOnboarding = true
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                }
            }
            .padding(16)
            .background(CodexTheme.sidebarBg)
        }
        .frame(width: 560, height: 430)
        .background(CodexTheme.canvasBg)
    }

    private func modeCard(title: String, subtitle: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundStyle(selected ? .blue : .secondary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                    }
                }
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(selected ? Color.blue.opacity(0.08) : CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.blue : CodexTheme.border, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func brainOptionRow(title: String, badge: String, badgeColor: Color, subtitle: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.primary)
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(badgeColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(badgeColor)
                    }
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: active ? "checkmark.circle.fill" : "chevron.right")
                    .foregroundStyle(active ? .green : .secondary)
            }
            .padding(12)
            .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Color.green.opacity(0.6) : CodexTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 2. Universal ⌘K Command Palette (Jump Across Threads, Routines, Spaces, Files & Actions)

struct PaletteEntry: Identifiable {
    var id: String
    var title: String
    var subtitle: String
    var category: String
    var icon: String
    var action: @MainActor () -> Void
}

struct CommandPaletteSheet: View {
    @ObservedObject var desk: Desk
    var onTriggerLiveVoice: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var entries: [PaletteEntry] {
        var list: [PaletteEntry] = [
            PaletteEntry(id: "act:new", title: "New Thread", subtitle: "Start a fresh conversation (⌘N)", category: "Action", icon: "square.and.pencil") { desk.start() },
            PaletteEntry(id: "act:snip", title: "Capture Screen Area", subtitle: "Snip any part of your screen into chat (⌘⇧L)", category: "Action", icon: "camera.viewfinder") { desk.captureScreenSnipToChat() },
            PaletteEntry(id: "act:canvas", title: "Open Writing Canvas", subtitle: "Edit drafts side-by-side, polish with AI & export PDF", category: "Action", icon: "doc.richtext") {
                desk.inspectorTab = .canvas; desk.settings.showRightPane = true
            },
            PaletteEntry(id: "act:browser", title: "Open Built-In Browser", subtitle: "Multi-tab interactive web browser", category: "Action", icon: "safari") {
                desk.inspectorTab = .browser; desk.settings.showRightPane = true
            },
            PaletteEntry(id: "act:voice", title: "Toggle Hands-Free Live Voice Chat", subtitle: "Speak naturally with streaming voice replies", category: "Action", icon: "waveform.circle") {
                onTriggerLiveVoice?()
            },
            PaletteEntry(id: "act:memory", title: "Memory, Spaces & Routines", subtitle: "Edit saved memories, spaces & 1-click routines", category: "Action", icon: "books.vertical") {
                desk.knowledgeSheetTab = .memory; desk.showKnowledgeSheet = true
            },
            PaletteEntry(id: "act:mode", title: "Switch to \(desk.settings.experienceMode == .everyday ? "Code" : "Everyday") Mode", subtitle: "Toggle between calm Everyday and full Coding workstation", category: "Action", icon: "slider.horizontal.3") {
                desk.toggleExperienceMode()
            },
            PaletteEntry(id: "act:unload", title: "Unload Local Models (Free RAM)", subtitle: "Reclaim unified memory from loaded Ollama models", category: "Action", icon: "memorychip") {
                desk.unloadRunningLocalModels()
            },
            PaletteEntry(id: "act:bench", title: "Benchmark Local Models", subtitle: "Measure real tok/s and TTFT to optimize Smart Auto routing", category: "Action", icon: "gauge.with.dots.needle.67percent") {
                desk.modelManagerTab = .offline
                desk.showModelManager = true
                desk.benchmarkAllInstalledModels()
            },
            PaletteEntry(id: "act:parallel", title: "Parallel Sub-Agents (/parallel)", subtitle: "Fan out 2–4 specialist workers to research or analyze together", category: "Action", icon: "person.3.sequence.fill") {
                if !desk.prompt.hasPrefix("/parallel ") {
                    desk.prompt = "/parallel " + desk.prompt
                }
            },
            PaletteEntry(id: "act:sync", title: "Sync Chats & Memories via iCloud Drive", subtitle: "Merge threads with your iPhone privately", category: "Action", icon: "icloud.and.arrow.up") {
                desk.syncWithiCloudNow()
            },
            PaletteEntry(id: "act:models", title: "Settings & Models", subtitle: "Manage local models, free cloud keys & updates (⌘,)", category: "Action", icon: "gearshape") {
                desk.showModelManager = true
            },
            PaletteEntry(id: "act:guide", title: "Run Welcome Guide", subtitle: "Re-open the quick Everyday / Code setup wizard", category: "Action", icon: "hand.wave") {
                desk.showOnboarding = true
            }
        ]

        if desk.activeWorkspaceURL != nil {
            list.append(PaletteEntry(id: "act:wt", title: "New Isolated Git Worktree Thread", subtitle: "Parallel branch worktree for safe refactoring", category: "Git", icon: "arrow.triangle.branch") {
                desk.startIsolatedWorktreeThread()
            })
        }

        for r in desk.routines {
            list.append(PaletteEntry(id: "routine:\(r.id.uuidString)", title: r.title, subtitle: String(r.prompt.prefix(70)), category: "Routine", icon: r.icon) {
                desk.runRoutine(r)
            })
        }

        for sp in desk.spaces {
            list.append(PaletteEntry(id: "space:\(sp.id.uuidString)", title: "Use Space: \(sp.name)", subtitle: "\(sp.documents.count) indexed doc(s)", category: "Space", icon: sp.icon) {
                desk.assignSpaceToCurrentChat(sp.id)
            })
        }

        for c in desk.chats.prefix(25) {
            list.append(PaletteEntry(id: "chat:\(c.id.uuidString)", title: c.title, subtitle: c.workspaceName ?? "Thread", category: "Thread", icon: "bubble.left") {
                desk.current = c.id
            })
        }

        for f in desk.workspaceFiles.prefix(60) {
            list.append(PaletteEntry(id: "file:\(f.relativePath)", title: f.relativePath, subtitle: "Open in Mini-IDE", category: "File", icon: "doc.text") {
                desk.openWorkspaceFilePreview(f.relativePath)
            })
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return Array(list.prefix(18)) }
        return Array(list.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.subtitle.localizedCaseInsensitiveContains(q)
                || $0.category.localizedCaseInsensitiveContains(q)
        }.prefix(20))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                TextField("Jump to a thread, routine, space, file, or action…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($searchFocused)
                    .onSubmit {
                        if let first = entries.first {
                            dismiss()
                            first.action()
                        }
                    }
                Text("ESC")
                    .font(.system(size: 10, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(CodexTheme.sidebarBg)

            Divider().opacity(0.6)

            ScrollView {
                VStack(spacing: 3) {
                    ForEach(entries) { entry in
                        Button {
                            dismiss()
                            entry.action()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.icon)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(entry.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(entry.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(entry.category)
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CodexTheme.subtleHover, in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if entries.isEmpty {
                        Text("No matching commands, threads, or files.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(24)
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 560, height: 420)
        .background(CodexTheme.canvasBg)
        .onAppear { searchFocused = true }
    }
}

// MARK: - 3. Clean Collapsible Multi-Step Live Progress Checklist

struct LiveTaskChecklistCard: View {
    let tools: [ToolActivity]
    @State private var expanded = true

    var body: some View {
        let doneCount = tools.filter { $0.status == .completed }.count
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.14)) { expanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Image(systemName: "checklist")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.blue)
                    Text("Progress (\(doneCount)/\(tools.count) steps)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tools) { t in
                        HStack(spacing: 7) {
                            switch t.status {
                            case .running:
                                CalmSpinner(size: 10)
                            case .completed:
                                Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(.green)
                            case .pendingApproval:
                                Image(systemName: "hand.raised.fill").font(.caption2).foregroundStyle(.orange)
                            case .failed, .rejected:
                                Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.red)
                            case .reverted:
                                Image(systemName: "arrow.uturn.backward.circle").font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(t.summary)
                                .font(.system(size: 11.5))
                                .foregroundStyle(t.status == .running ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
    }
}
