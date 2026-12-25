import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct IOSSetupView: View {
    @ObservedObject var store: LambDaStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var bonjour = IOSBonjourMacFinder()
    @State private var draftKeys: [IOSProviderID: String] = [:]
    @State private var macAddress = ""
    @State private var newMemory = ""
    @State private var showSyncPicker = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    appleOnDeviceCard
                } header: {
                    Text("Built-In Private AI (Zero Cloud Logging)")
                } footer: {
                    Text("Apple On-Device runs completely inside Apple's hardware sandbox on iPhone 15 Pro, iPhone 16/17, and M-series iPads running iOS 26+. Nothing leaves your phone.")
                }

                Section {
                    Picker("Style", selection: $store.settings.appMode) {
                        ForEach(IOSAppMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Text Size", selection: $store.settings.textScale) {
                        ForEach(IOSTextScale.allCases) { scale in
                            Text(scale.rawValue).tag(scale)
                        }
                    }

                    Toggle("Auto-Read Replies Aloud", isOn: $store.settings.autoReadAloud)
                    Toggle("Chime When Done Thinking", isOn: $store.settings.playBellSound)
                    Toggle("Allow Local AI to Search the Web", isOn: $store.settings.allowWebSearch)
                } header: {
                    Text("Comfort & Display")
                } footer: {
                    Text("Everyday Mode keeps LambDa warm, simple, and clutter-free. Web Search lets private on-device AI look up public articles, recipes, and docs while keeping your chats on your device.")
                }

                Section {
                    ForEach(IOSProviderID.allCases.filter(\.isCloud)) { provider in
                        providerRow(provider)
                    }
                } header: {
                    Text("Free Online AI (Works Anywhere)")
                } footer: {
                    Text("Privacy guide: Green = Private on your device or Home Mac. Blue = Free cloud with API no-training policy (Groq, Cerebras). Amber = Free cloud that may log or train on prompts (Gemini, OpenRouter, Mistral, GitHub) — great for recipes & general help, avoid private medical or financial info.")
                }

                Section {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.green)
                        Text("Private · Home Wi-Fi")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                        Spacer()
                        if bonjour.isSearching {
                            ProgressView().controlSize(.small)
                        }
                    }

                    if !bonjour.discoveredMacs.isEmpty {
                        ForEach(bonjour.discoveredMacs) { mac in
                            Button {
                                macAddress = mac.baseURL
                                store.settings.homeMacOllamaURL = mac.baseURL
                                Task { await store.refreshHomeMacModels() }
                            } label: {
                                HStack {
                                    Image(systemName: "desktopcomputer").foregroundStyle(.teal)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(mac.name).font(.subheadline.weight(.semibold))
                                        Text(mac.baseURL).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("Connect").font(.caption.bold()).foregroundStyle(.teal)
                                }
                            }
                        }
                    }

                    TextField("http://192.168.1.50:11434", text: $macAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    HStack {
                        Button("Connect to Home Mac") {
                            store.settings.homeMacOllamaURL = macAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task { await store.refreshHomeMacModels() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        Spacer()
                        if store.homeMacOnline {
                            Label("\(store.homeMacModels.count) models", systemImage: "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(.green)
                        }
                    }
                } header: {
                    Text("Home Mac Offline Bridge (Auto-Discovery)")
                } footer: {
                    Text("Turn on “Advertise local Ollama on Home Wi-Fi” in LambDa on your Mac to discover it here automatically in 1 tap — or enter its IP manually.")
                }

                Section {
                    if store.autoSyncConnected {
                        HStack {
                            Label("Auto-Sync Connected", systemImage: "checkmark.icloud.fill")
                                .foregroundStyle(.green)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("Sync Now") {
                                store.autoSyncIfConnected()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button("Change Sync File") { showSyncPicker = true }
                            .font(.caption)
                        Button("Disconnect Auto-Sync", role: .destructive) {
                            store.disconnectAutoSync()
                        }
                        .font(.caption)
                    } else {
                        Button {
                            showSyncPicker = true
                        } label: {
                            Label("Connect iCloud Sync File Once (Auto-Sync)", systemImage: "icloud.and.arrow.up")
                        }
                    }
                    if !store.syncStatus.isEmpty {
                        Text(store.syncStatus).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Mac ↔ iPhone Automatic Sync")
                } footer: {
                    Text("Pick iCloud Drive → LambDa → lambda-sync-v1.json once. LambDa saves a secure bookmark and syncs automatically on launch and after each message.")
                }

                Section {
                    HStack {
                        TextField("Add preference (e.g. “Simple explanations”)…", text: $newMemory)
                        Button("Add") {
                            store.addMemory(newMemory)
                            newMemory = ""
                        }
                        .disabled(newMemory.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(store.memories) { item in
                        HStack {
                            Text(item.text).font(.subheadline)
                            Spacer()
                            Button(role: .destructive) {
                                store.deleteMemory(id: item.id)
                            } label: {
                                Image(systemName: "trash").font(.caption)
                            }
                        }
                    }
                } header: {
                    Text("Local Personal Memory")
                } footer: {
                    Text("Saved privately on your iPhone. Delete any item anytime.")
                }
            }
            .navigationTitle("LambDa Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .fileImporter(isPresented: $showSyncPicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let first = urls.first {
                    store.syncWithMacFile(first)
                }
            }
            .onAppear {
                store.refreshAppleOnDevice()
                bonjour.startSearching()
                for p in IOSProviderID.allCases where p.isCloud {
                    draftKeys[p] = store.keys[p] ?? ""
                }
                macAddress = store.settings.homeMacOllamaURL
            }
            .onDisappear {
                bonjour.stopSearching()
            }
        }
    }

    private var appleOnDeviceCard: some View {
        let avail = store.appleOnDeviceAvailability
        let isActive = store.activeModel?.provider == .appleOnDevice
        let badgeColor: Color = avail.isAvailable ? .green : (avail == .appleIntelligenceNotEnabled ? .orange : .secondary)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple On-Device Intelligence")
                        .font(.headline)
                    Text(avail.shortBadge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(badgeColor)
                }
                Spacer()
                if isActive {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                }
            }

            Text(avail.friendlyDetail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if avail.isAvailable && !isActive {
                Button {
                    store.settings.selectedModelID = IOSModelOption.appleOnDevice.id
                    dismiss()
                } label: {
                    Label("Use Apple On-Device (100% Private)", systemImage: "lock.shield.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else if avail == .appleIntelligenceNotEnabled, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: settingsURL) {
                    Label("Open iPhone Settings", systemImage: "gear")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func providerRow(_ provider: IOSProviderID) -> some View {
        let connected = !(store.keys[provider] ?? "").isEmpty
        let isTesting = store.testingProvider == provider
        let tier = provider.privacyTier
        let tierColor: Color = tier == .cloudMayLog ? .orange : .blue
        let binding = Binding<String>(
            get: { draftKeys[provider] ?? "" },
            set: { draftKeys[provider] = $0 }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(provider.displayName)
                            .font(.headline)
                        if connected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.subheadline)
                        }
                    }
                    HStack(spacing: 4) {
                        Image(systemName: tier.systemIcon)
                            .font(.caption2)
                        Text(tier.shortLabel)
                            .font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tierColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(tierColor)

                    Text(provider.friendlySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(provider.privacyNote)
                        .font(.caption2)
                        .foregroundStyle(tier == .cloudMayLog ? Color.orange : Color.secondary)
                }
                Spacer()
                if let url = provider.keyURL {
                    Link("Get Key", destination: url)
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                }
            }

            HStack(spacing: 8) {
                SecureField(provider.keyPlaceholder, text: binding)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    Task { await store.saveAndTestCloudKey(provider, key: draftKeys[provider] ?? "") }
                } label: {
                    if isTesting {
                        ProgressView()
                    } else {
                        Text(connected ? "Save" : "Connect")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(isTesting || (draftKeys[provider] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)

                if connected {
                    Button(role: .destructive) {
                        draftKeys[provider] = ""
                        store.removeCloudKey(provider)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let err = store.providerError[provider], !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }
}
