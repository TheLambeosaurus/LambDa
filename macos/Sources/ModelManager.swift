import SwiftUI

struct ModelManagerSheet: View {
    @ObservedObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: ModelCategory? = nil
    @State private var filterText = ""
    @State private var customTag = ""
    @State private var showEndpointConfig = false
    @State private var pendingDeleteTag: String? = nil
    @State private var draftKeys: [CloudProviderID: String] = [:]
    @State private var mcpName = ""
    @State private var mcpCommand = ""
    @State private var mcpArgs = ""
    @State private var copiedDiagnostics = false

    private var totalRAM: Int { SystemSpecs.totalRAMGB }
    private var freeDisk: Double { SystemSpecs.freeDiskGB }

    var body: some View {
        VStack(spacing: 0) {
            // Unified Codex Settings & Models Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(CodexTheme.cardBg)
                        .frame(width: 32, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(CodexTheme.border, lineWidth: 1))
                    Image(systemName: headerIcon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings")
                        .font(.system(size: 16, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle()
                            .fill((desk.ollamaOnline || desk.appleOnDeviceAvailability.isAvailable) ? Color.green : Color.orange)
                            .frame(width: 6.5, height: 6.5)
                        let privateCount = desk.installedModels.count + (desk.appleOnDeviceAvailability.isAvailable ? 1 : 0)
                        Text(privateCount > 0 ? "\(privateCount) local" : "No local models")
                        Text("·")
                        Text("\(desk.configuredCloudModels.count) free online")
                        if !desk.mcpTools.isEmpty {
                            Text("·")
                            Text("\(desk.mcpTools.count) MCP")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                Spacer()

                Picker("", selection: $desk.modelManagerTab) {
                    ForEach(ModelManagerTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 360)

                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CodexTheme.primaryActionBg, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(CodexTheme.primaryActionFg)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            .background(CodexTheme.sidebarBg)

            Divider().opacity(0.6)

            switch desk.modelManagerTab {
            case .general:
                generalSettingsView
            case .offline:
                offlineModelsView
            case .freeOnline:
                freeOnlineModelsView
            case .mcp:
                mcpServersView
            }
        }
        .frame(width: 780, height: 640)
        .background(CodexTheme.canvasBg)
        .onAppear {
            for p in CloudProviderID.allCases {
                draftKeys[p] = desk.providerKeys[p] ?? ""
            }
            Task { await desk.refreshOpenRouterFreeCatalog() }
        }
        .alert(
            "Remove \(pendingDeleteTag ?? "") from this Mac?",
            isPresented: Binding(get: { pendingDeleteTag != nil }, set: { if !$0 { pendingDeleteTag = nil } })
        ) {
            Button("Remove", role: .destructive) {
                if let tag = pendingDeleteTag { desk.deleteModel(tag) }
                pendingDeleteTag = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteTag = nil }
        } message: {
            Text("This frees local disk space. You can download it again anytime.")
        }
    }

    // MARK: - Tab 0: Unified General Settings (Codex Style)

    private var headerIcon: String {
        switch desk.modelManagerTab {
        case .general: return "gearshape"
        case .offline: return "cpu"
        case .freeOnline: return "cloud"
        case .mcp: return "puzzlepiece.extension"
        }
    }

    private var generalSettingsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsCard(title: "Workspace & Mode") {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Experience").font(.caption).foregroundStyle(.secondary)
                            Picker("Experience", selection: $desk.settings.experienceMode) {
                                ForEach(ExperienceMode.allCases) { m in Text(m.rawValue).tag(m) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .onChange(of: desk.settings.experienceMode) {
                                if desk.settings.experienceMode == .everyday { desk.compareMode = false }
                            }
                        }
                        if desk.settings.experienceMode != .everyday {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Coding Mode").font(.caption).foregroundStyle(.secondary)
                                Picker("Mode", selection: $desk.settings.codingMode) {
                                    ForEach(CodingMode.allCases) { m in Text(m.rawValue).tag(m) }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                            }
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Persona").font(.caption).foregroundStyle(.secondary)
                            Picker("Persona", selection: $desk.settings.persona) {
                                ForEach(AssistantPersona.allCases) { p in Text(p.rawValue).tag(p) }
                            }
                            .labelsHidden()
                        }
                    }
                }

                settingsCard(title: "Behavior & Privacy") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Allow Live Browser & Web Research for local models", isOn: $desk.settings.allowWebSearch)
                        Toggle("Auto-approve workspace file edits without prompting", isOn: $desk.settings.autoApproveEdits)
                        Toggle("Press Return to send (Shift+Return for new line)", isOn: $desk.settings.sendOnReturn)
                        HStack {
                            Toggle("Ring bell when done thinking or needing input", isOn: $desk.settings.playBellSound)
                            Spacer()
                            Button("Test") {
                                LambDaBell.ring(forNeedInput: false)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Toggle("Confirm every browser click (not just sensitive actions)", isOn: Binding(
                            get: { desk.browser.confirmEveryClick },
                            set: { desk.browser.confirmEveryClick = $0 }
                        ))
                    }
                    .font(.system(size: 13))
                }

                settingsCard(title: "Model Parameters") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 18) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Context Window").font(.caption).foregroundStyle(.secondary)
                                Picker("Context", selection: $desk.settings.contextLength) {
                                    Text("4K (Fast)").tag(4096)
                                    Text("8K (Balanced)").tag(8192)
                                    Text("16K (Large)").tag(16384)
                                    Text("32K (Heavy)").tag(32768)
                                }
                                .labelsHidden()
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Temperature").font(.caption).foregroundStyle(.secondary)
                                Picker("Temp", selection: $desk.settings.temperature) {
                                    ForEach(TemperaturePreset.allCases) { t in Text(t.rawValue).tag(t) }
                                }
                                .labelsHidden()
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Auto-Free Idle RAM").font(.caption).foregroundStyle(.secondary)
                                Picker("Idle RAM", selection: $desk.settings.idleUnloadMinutes) {
                                    Text("Off").tag(0)
                                    Text("2 min").tag(2)
                                    Text("5 min").tag(5)
                                    Text("10 min").tag(10)
                                    Text("15 min").tag(15)
                                }
                                .labelsHidden()
                            }
                            Spacer()
                        }

                        Divider().opacity(0.45)

                        HStack(spacing: 10) {
                            Button {
                                dismiss()
                                desk.compactCurrentChat()
                            } label: {
                                Label("Compact Current Thread", systemImage: "arrow.down.right.and.arrow.up.left")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(desk.running || (desk.activeChat?.messages.count ?? 0) < 4)

                            Button {
                                desk.unloadRunningLocalModels()
                            } label: {
                                Label("Free RAM Now", systemImage: "memorychip")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!desk.ollamaOnline)
                            .help("Unload loaded Ollama models from RAM immediately")

                            Spacer()

                            Button("Welcome Guide") {
                                dismiss()
                                desk.showOnboarding = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                settingsCard(title: "Custom Instructions") {
                    TextEditor(text: $desk.settings.customInstructions)
                        .font(.system(size: 12.5))
                        .frame(height: 82)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(CodexTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(CodexTheme.border, lineWidth: 1))
                }

                settingsCard(title: "iPhone Sync & Home Wi-Fi Bridge") {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Toggle("Sync chats, memories & routines privately via iCloud Drive", isOn: $desk.settings.enableiCloudSync)
                                .onChange(of: desk.settings.enableiCloudSync) {
                                    if desk.settings.enableiCloudSync { desk.syncWithiCloudNow() }
                                }
                            Spacer()
                            Button("Sync Now") {
                                desk.syncWithiCloudNow()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!LambDaICloudSync.isAvailable)
                        }
                        if !desk.syncStatusMessage.isEmpty {
                            Text(desk.syncStatusMessage).font(.caption).foregroundStyle(.secondary)
                        } else if !LambDaICloudSync.isAvailable {
                            Text("Sign in to iCloud Drive in System Settings to enable Mac ↔ iPhone sync.")
                                .font(.caption).foregroundStyle(.secondary)
                        }

                        Divider().opacity(0.5)

                        Toggle("Advertise local Ollama on Home Wi-Fi (Bonjour auto-discovery for iPhone)", isOn: $desk.settings.shareOllamaOnLAN)
                            .onChange(of: desk.settings.shareOllamaOnLAN) {
                                desk.syncBonjourAdvertisement()
                            }
                        Text("Lets LambDa on your iPhone find this Mac in 1 tap on home Wi-Fi (also run Ollama with OLLAMA_HOST=0.0.0.0:11434 to accept LAN connections).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 13))
                }

                settingsCard(title: "App Updates") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("LambDa v\(AppUpdater.currentVersion) · Quick-Ask ⌥Space")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("owner/repo", text: $desk.settings.updateGitHubRepo)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 210)
                            Button(desk.checkingUpdates ? "Checking…" : "Check Updates") {
                                desk.checkForUpdates()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(desk.checkingUpdates || desk.installingUpdate || desk.settings.updateGitHubRepo.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if desk.installingUpdate {
                            HStack(spacing: 8) {
                                CalmSpinner(size: 12)
                                Text(desk.updateInstallStatus.isEmpty ? "Installing update…" : desk.updateInstallStatus)
                                    .font(.caption)
                                    .foregroundStyle(.blue)
                            }
                        } else if !desk.updateError.isEmpty {
                            Text(desk.updateError).font(.caption).foregroundStyle(.orange)
                        } else if let res = desk.updateResult {
                            HStack(spacing: 8) {
                                Image(systemName: res.hasUpdate ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(res.hasUpdate ? .blue : .green)
                                    .font(.caption)
                                Text(res.hasUpdate ? "Update v\(res.latestVersion) available!" : "Up to date (v\(res.currentVersion))")
                                    .font(.caption)
                                Spacer()
                                if res.hasUpdate {
                                    if res.zipDownloadURL != nil {
                                        Button("Install & Restart") {
                                            desk.installAvailableUpdate()
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.blue)
                                        .controlSize(.mini)
                                    }
                                    Link("DMG", destination: res.downloadURL)
                                        .font(.caption.bold())
                                }
                            }
                        }
                    }
                }

                settingsCard(title: "Diagnostics & Reliability") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Local diagnostic logs are saved in lambda.log with API keys and passwords automatically redacted. Chat history automatically rotates a backup copy (chats.json.bak) for recovery.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button {
                                let report = desk.buildDiagnosticReport()
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(report, forType: .string)
                                copiedDiagnostics = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                    copiedDiagnostics = false
                                }
                            } label: {
                                Label(copiedDiagnostics ? "Copied Diagnostic Report" : "Copy Diagnostic Report", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                AppLogger.shared.info("diagnostics", "User opened diagnostic log file")
                                let logURL = AppLogger.shared.logFileURL
                                if FileManager.default.fileExists(atPath: logURL.path) {
                                    NSWorkspace.shared.activateFileViewerSelecting([logURL])
                                } else {
                                    NSWorkspace.shared.open(dataFolder)
                                }
                            } label: {
                                Label("Reveal Log File", systemImage: "folder")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(CodexTheme.border, lineWidth: 1))
    }

    // MARK: - Tab 1: Offline (Local Ollama)

    private var offlineModelsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("100% private on-device models via Ollama")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !desk.ollamaOnline {
                    if desk.ollamaInstalledLocally {
                        Button(desk.startingOllama ? "Starting…" : "Start Ollama") {
                            desk.startLocalOllama()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.primary)
                        .controlSize(.small)
                    } else {
                        Button(desk.installingOllama ? desk.ollamaInstallStatus : "1-Click Install Ollama") {
                            desk.installAndStartOllama()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.primary)
                        .controlSize(.small)
                        .disabled(desk.installingOllama)
                    }
                }
                Button {
                    showEndpointConfig.toggle()
                } label: {
                    Label("Endpoint", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    Task { await desk.refreshModels() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Refresh local Ollama models")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.025))

            if showEndpointConfig {
                HStack(spacing: 8) {
                    Text("Local Ollama URL:")
                        .font(.caption.weight(.medium))
                    TextField("http://127.0.0.1:11434", text: $desk.settings.ollamaBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Button("Reconnect") {
                        Task { await desk.refreshModels() }
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Featured Built-In Hardware Sandbox: Apple On-Device Intelligence
                    appleOnDeviceCard

                    Divider()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.shield.fill")
                                    .foregroundStyle(.green)
                                Text("Installed Offline Ollama Models (\(desk.installedModels.count))")
                                    .font(.headline)
                            }
                            Spacer()
                            if desk.benchmarkingModels {
                                HStack(spacing: 6) {
                                    CalmSpinner(size: 11)
                                    Text(desk.benchmarkStatus.isEmpty ? "Benchmarking…" : desk.benchmarkStatus)
                                        .font(.caption)
                                        .foregroundStyle(.blue)
                                        .lineLimit(1)
                                    Button("Stop") {
                                        desk.cancelBenchmark()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            } else if desk.ollamaOnline && !desk.installedModels.isEmpty {
                                Button {
                                    desk.benchmarkAllInstalledModels()
                                } label: {
                                    Label("Benchmark Speed", systemImage: "gauge.with.dots.needle.67percent")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(desk.anyThreadRunning)
                                .help("Measure real tok/s and TTFT on this Mac to supercharge Smart Auto routing")
                            }
                            Text("Private · On-Device")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }

                        if desk.installedModels.isEmpty {
                            HStack(spacing: 10) {
                                Text("No local Ollama models detected yet. Download one below, or switch to the Free Online tab for instant cloud models.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Free Online →") {
                                    desk.modelManagerTab = .freeOnline
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(12)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                        } else {
                            ForEach(desk.installedModels) { model in
                                installedModelRow(model)
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Download More Offline Models")
                                .font(.headline)
                            Spacer()
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption)
                                TextField("Search models…", text: $filterText)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .frame(width: 150)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                categoryPill(nil, title: "All")
                                ForEach(ModelCategory.allCases) { cat in
                                    categoryPill(cat, title: cat.rawValue)
                                }
                            }
                        }

                        let filteredCatalog = CatalogModel.all.filter { item in
                            if let selectedCategory, item.category != selectedCategory { return false }
                            if filterText.isEmpty { return true }
                            return item.displayName.localizedCaseInsensitiveContains(filterText)
                                || item.tag.localizedCaseInsensitiveContains(filterText)
                                || item.summary.localizedCaseInsensitiveContains(filterText)
                                || item.tags.contains { $0.localizedCaseInsensitiveContains(filterText) }
                        }

                        LazyVStack(spacing: 8) {
                            ForEach(filteredCatalog) { item in
                                catalogModelRow(item)
                            }
                        }
                    }
                }
                .padding(16)
            }

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(.secondary)
                TextField("Pull any Ollama model tag (e.g. qwen2.5-coder:7b, mistral:7b, starcoder2:7b)…", text: $customTag)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onSubmit { pullCustom() }
                Button("Download") { pullCustom() }
                    .buttonStyle(.bordered)
                    .disabled(customTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
            .background(CodexTheme.sidebarBg)
        }
    }

    // MARK: - Tab 2: Free Online Cloud Models

    private var freeOnlineModelsView: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.icloud.fill")
                        .foregroundStyle(.orange)
                    Text("Official $0 Free Cloud Tiers — keys are stored securely in your Mac's Apple Keychain, while prompts are sent to each provider's servers. Use Offline / Apple On-Device for private medical, financial, or personal info.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await desk.refreshOpenRouterFreeCatalog() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh live OpenRouter free models")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        privacyLegendPill(icon: "lock.shield.fill", text: "Private · On-Device (Offline tab)", color: .green)
                        privacyLegendPill(icon: "cloud.fill", text: "No Training (Groq, Cerebras)", color: .blue)
                        privacyLegendPill(icon: "exclamationmark.icloud.fill", text: "May Log (Gemini, OpenRouter, Mistral, GitHub)", color: .orange)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.orange.opacity(0.06))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(CloudProviderID.allCases) { provider in
                        freeProviderCard(provider)
                    }
                }
                .padding(16)
            }
        }
    }

    private func freeProviderCard(_ provider: CloudProviderID) -> some View {
        let isConnected = !(desk.providerKeys[provider] ?? "").isEmpty
        let models = desk.cloudCatalogByProvider[provider] ?? provider.defaultModels
        let isTesting = desk.testingProvider == provider
        let errorMsg = desk.providerErrors[provider]
        let keyBinding = Binding<String>(
            get: { draftKeys[provider] ?? "" },
            set: { draftKeys[provider] = $0 }
        )

        let tier = provider.privacyTier
        let tierColor: Color = tier == .cloudMayLog ? .orange : .blue

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(provider.displayName)
                            .font(.system(size: 14.5, weight: .semibold))
                        HStack(spacing: 4) {
                            Image(systemName: tier.systemIcon)
                                .font(.system(size: 9.5))
                            Text(tier.shortLabel)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(tierColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(tierColor)

                        if isConnected {
                            HStack(spacing: 4) {
                                Circle().fill(.green).frame(width: 6, height: 6)
                                Text("Connected · \(models.count)")
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14), in: Capsule())
                            .foregroundStyle(.green)
                        }
                    }
                    Text(provider.tagline)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(provider.privacyNote)
                        .font(.system(size: 11))
                        .foregroundStyle(tier == .cloudMayLog ? Color.orange : Color.secondary)
                }
                Spacer()
                Link(destination: provider.keyPageURL) {
                    Label("Get Free Key", systemImage: "arrow.up.right.square")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Key Input Row
            HStack(spacing: 8) {
                SecureField(provider.keyPlaceholder, text: keyBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .onSubmit {
                        Task { await desk.saveAndTestProviderKey(provider, key: draftKeys[provider] ?? "") }
                    }

                Button {
                    Task { await desk.saveAndTestProviderKey(provider, key: draftKeys[provider] ?? "") }
                } label: {
                    if isTesting {
                        CalmSpinner(size: 11).frame(width: 72)
                    } else {
                        Text(isConnected ? "Update" : "Connect")
                            .frame(minWidth: 64)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                .disabled(isTesting || (draftKeys[provider] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)

                if isConnected {
                    Button(role: .destructive) {
                        draftKeys[provider] = ""
                        desk.removeProviderKey(provider)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Disconnect & remove saved key")
                }
            }

            if let errorMsg, !errorMsg.isEmpty {
                Text(errorMsg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }

            // Available Free Models Grid (always previewable; selectable once connected!)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(models.prefix(8)) { model in
                    let isSelected = desk.selectedModel == model.id
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(model.displayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(model.contextLabel)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                if model.supportsTools { capPill("Tools", color: .blue) }
                                if model.supportsThinking { capPill("Think", color: .purple) }
                                if model.supportsVision { capPill("Vision", color: .orange) }
                            }
                            Text(model.modelID)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if isSelected {
                            Label("Active", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.blue)
                        } else if isConnected {
                            Button("Use") {
                                desk.selectedModel = model.id
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Text("Free")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        isSelected ? Color.blue.opacity(0.11) : Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                }
            }
        }
        .padding(13)
        .background(
            isConnected ? Color.blue.opacity(0.04) : Color.primary.opacity(0.025),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isConnected ? Color.blue.opacity(0.32) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Apple On-Device Hardware Sandbox Card & Local Model Rows

    private var appleOnDeviceCard: some View {
        let avail = desk.appleOnDeviceAvailability
        let isActive = desk.isUsingAppleOnDevice
        let badgeColor: Color = avail.isAvailable ? .green : (avail.canOpenSystemSettings ? .orange : .secondary)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                    .frame(width: 34, height: 34)
                    .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text("Apple On-Device Intelligence")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Private · Hardware Sandbox")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                        Text(avail.shortBadge)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(badgeColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(badgeColor)
                    }
                    Text(avail.detailMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        capPill("Zero Downloads", color: .green)
                        capPill("Zero API Keys", color: .secondary)
                        capPill("Zero Cloud Logging", color: .green)
                        capPill("Everyday & Quick Chat", color: .secondary)
                    }
                }

                Spacer()

                if isActive {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                } else if avail.isAvailable {
                    Button("Use On-Device") {
                        desk.selectedModel = AppleOnDeviceEngine.modelID
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.small)
                } else if avail.canOpenSystemSettings {
                    Button("Enable in Settings") {
                        AppleOnDeviceEngine.openAppleIntelligenceSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(
            isActive ? Color.green.opacity(0.10) : Color.green.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 11)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(isActive ? Color.green.opacity(0.50) : Color.green.opacity(0.24), lineWidth: 1)
        )
    }

    private func privacyLegendPill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9.5))
            Text(text).font(.system(size: 10, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.13), in: Capsule())
        .foregroundStyle(color)
    }

    private func installedModelRow(_ model: InstalledModel) -> some View {
        let isActive = desk.selectedModel == model.name
        let isLoaded = desk.runningModels.contains { $0.name == model.name }

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(model.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(model.name)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if isLoaded {
                        HStack(spacing: 3) {
                            Circle().fill(.green).frame(width: 6, height: 6)
                            Text("Loaded")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.14), in: Capsule())
                        .foregroundStyle(.green)
                    }
                }
                HStack(spacing: 6) {
                    Text(String(format: "%.1f GB", model.sizeGB))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if !model.quantization.isEmpty {
                        capPill(model.quantization.uppercased(), color: .secondary)
                    }
                    if !model.runner.isEmpty {
                        capPill(model.runner.uppercased(), color: .secondary)
                    }
                    if model.supportsTools { capPill("Tools", color: .blue) }
                    if model.supportsThinking { capPill("Think", color: .purple) }
                    if model.supportsVision { capPill("Vision", color: .orange) }
                    if let bench = desk.modelBenchmarks[model.name] {
                        capPill(bench.detailedBadge, color: .teal)
                    }
                }
            }
            Spacer()
            if desk.ollamaOnline && !desk.benchmarkingModels && !desk.anyThreadRunning {
                Button {
                    desk.benchmarkSingleModel(model.name)
                } label: {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Measure this model's real tok/s & TTFT on your Mac")
            }
            if isActive {
                Label("Active", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
            } else {
                Button("Select") {
                    desk.selectedModel = model.name
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if desk.installedModels.count > 1 {
                Button(role: .destructive) {
                    pendingDeleteTag = model.name
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Delete model from disk")
            }
        }
        .padding(11)
        .background(
            isActive ? CodexTheme.elevatedBg : CodexTheme.cardBg,
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isActive ? Color.primary.opacity(0.22) : CodexTheme.border, lineWidth: 1)
        )
    }

    private func catalogModelRow(_ item: CatalogModel) -> some View {
        let isInstalled = desk.installedModels.contains { $0.name == item.tag }
        let pull = desk.pullingModels[item.tag]
        let fit = item.fit(forRAMGB: totalRAM)
        let lowDisk = (freeDisk - item.sizeGB) < 4.0

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(item.tag)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        fitPill(fit)
                    }
                    Text(item.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(String(format: "%.1f GB", item.sizeGB))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(lowDisk && !isInstalled ? Color.orange : Color.secondary)
                        ForEach(item.tags, id: \.self) { t in
                            capPill(t, color: tagColor(t))
                        }
                        if lowDisk && !isInstalled {
                            Text("Low disk space")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Spacer()
                if let pull {
                    VStack(alignment: .trailing, spacing: 4) {
                        Button("Cancel") { desk.cancelPull(item.tag) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Text(pull.total > 0 ? "\(Int(pull.fraction * 100))%" : pull.status)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else if isInstalled {
                    if desk.selectedModel == item.tag {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                    } else {
                        Button("Use") {
                            desk.selectedModel = item.tag
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    Button {
                        desk.pullModel(item.tag)
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if let pull {
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: pull.total > 0 ? pull.fraction : 0.15)
                        .tint(.blue)
                    HStack {
                        Text(pull.status)
                        Spacer()
                        if pull.total > 0 {
                            Text(String(format: "%.2f / %.2f GB", Double(pull.completed) / 1e9, Double(pull.total) / 1e9))
                        }
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(11)
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
    }

    private func categoryPill(_ category: ModelCategory?, title: String) -> some View {
        let active = selectedCategory == category
        return Button(title) {
            selectedCategory = category
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(active ? CodexTheme.elevatedBg : CodexTheme.cardBg, in: Capsule())
        .foregroundStyle(active ? Color.primary : Color.secondary)
    }

    private func fitPill(_ fit: HardwareFit) -> some View {
        let color: Color = switch fit {
        case .great: .green
        case .tight: .orange
        case .heavy: .secondary
        }
        return Text(fit.label)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    private func capPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.13), in: Capsule())
            .foregroundStyle(color)
    }

    private func tagColor(_ tag: String) -> Color {
        switch tag.lowercased() {
        case "code", "agentic": return .secondary
        case "tools": return .blue
        case "think", "reasoning": return .purple
        case "vision": return .orange
        case "fast", "quick", "ultra-fast": return .green
        default: return .secondary
        }
    }

    private func pullCustom() {
        let clean = customTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        customTag = ""
        desk.pullModel(clean)
    }

    // MARK: - Tab 3: Local MCP stdio Tool Servers

    private var mcpServersView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .foregroundStyle(.purple)
                Text("Connect local Model Context Protocol (stdio) servers so your offline and free online models can call external tools (databases, GitHub, Playwright, notes, etc.) with approval.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open JSON") {
                    if !FileManager.default.fileExists(atPath: MCPConfigStore.configURL.path) {
                        try? MCPConfigStore.save(desk.mcpServers)
                    }
                    NSWorkspace.shared.open(MCPConfigStore.configURL)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    Task { await desk.reloadMCPServers() }
                } label: {
                    if desk.mcpReloading { CalmSpinner(size: 11) }
                    else { Label("Reload", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(desk.mcpReloading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.purple.opacity(0.06))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if desk.mcpServers.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "puzzlepiece.extension")
                                .font(.system(size: 30))
                                .foregroundStyle(.purple.opacity(0.65))
                            Text("No MCP Servers Configured")
                                .font(.headline)
                            Text("Add any stdio MCP server below (or edit mcp-servers.json in Claude Desktop format). Every MCP tool call asks for your approval before running.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 420)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(28)
                    } else {
                        ForEach(desk.mcpServers) { srv in
                            let st = desk.mcpStatuses.first { $0.name == srv.name }
                            let tools = desk.mcpTools.filter { $0.serverName == srv.name }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(!srv.enabled ? Color.secondary : ((st?.connected ?? false) ? Color.green : Color.orange))
                                        .frame(width: 8, height: 8)
                                    Text(srv.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text("\(srv.command) \(srv.args.joined(separator: " "))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { srv.enabled },
                                        set: { _ in desk.toggleMCPServer(name: srv.name) }
                                    ))
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    Button(role: .destructive) {
                                        desk.removeMCPServer(name: srv.name)
                                    } label: {
                                        Image(systemName: "trash").font(.caption)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }
                                if let err = st?.error, !err.isEmpty {
                                    Text(err).font(.caption).foregroundStyle(.orange)
                                }
                                if !tools.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 5) {
                                            ForEach(tools) { t in
                                                capPill(t.toolName, color: .purple)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(11)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                    }
                }
                .padding(16)
            }

            Divider()

            // Add MCP Server form
            HStack(spacing: 8) {
                TextField("Name (e.g. sqlite)", text: $mcpName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 135)
                TextField("Command (npx, python3)", text: $mcpCommand)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 175)
                TextField("Arguments (space-separated)", text: $mcpArgs)
                    .textFieldStyle(.roundedBorder)
                Button("Add") {
                    desk.addMCPServer(name: mcpName, command: mcpCommand, argsString: mcpArgs)
                    mcpName = ""; mcpCommand = ""; mcpArgs = ""
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .disabled(mcpName.trimmingCharacters(in: .whitespaces).isEmpty || mcpCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
            .background(Color.primary.opacity(0.03))
        }
    }
}
