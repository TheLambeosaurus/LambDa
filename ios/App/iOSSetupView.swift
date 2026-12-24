import SwiftUI
import UIKit

struct IOSSetupView: View {
    @ObservedObject var store: LambDaStore
    @Environment(\.dismiss) private var dismiss
    @State private var draftKeys: [IOSProviderID: String] = [:]
    @State private var macAddress = ""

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
                    Text("Home Mac Offline Bridge (Optional)")
                } footer: {
                    Text("If your Mac runs Ollama on the same Wi-Fi (with OLLAMA_HOST=0.0.0.0:11434), enter its local IP address to use your Mac's local models privately from your iPhone.")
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
            .onAppear {
                store.refreshAppleOnDevice()
                for p in IOSProviderID.allCases where p.isCloud {
                    draftKeys[p] = store.keys[p] ?? ""
                }
                macAddress = store.settings.homeMacOllamaURL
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
