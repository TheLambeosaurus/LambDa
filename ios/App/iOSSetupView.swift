import SwiftUI

struct IOSSetupView: View {
    @ObservedObject var store: LambDaStore
    @Environment(\.dismiss) private var dismiss
    @State private var draftKeys: [IOSProviderID: String] = [:]
    @State private var macAddress = ""

    var body: some View {
        NavigationStack {
            Form {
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
                } header: {
                    Text("Comfort & Display")
                } footer: {
                    Text("Everyday Mode keeps LambDa warm, simple, and clutter-free. Larger text makes reading effortless.")
                }

                Section {
                    ForEach(IOSProviderID.allCases.filter(\.isCloud)) { provider in
                        providerRow(provider)
                    }
                } header: {
                    Text("Free Online AI (Works Anywhere)")
                } footer: {
                    Text("All providers above offer official $0 free tiers with no credit card required. Google Gemini is the easiest all-around choice for everyday chat and photos.")
                }

                Section {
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
                for p in IOSProviderID.allCases where p.isCloud {
                    draftKeys[p] = store.keys[p] ?? ""
                }
                macAddress = store.settings.homeMacOllamaURL
            }
        }
    }

    private func providerRow(_ provider: IOSProviderID) -> some View {
        let connected = !(store.keys[provider] ?? "").isEmpty
        let isTesting = store.testingProvider == provider
        let binding = Binding<String>(
            get: { draftKeys[provider] ?? "" },
            set: { draftKeys[provider] = $0 }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(provider.displayName)
                            .font(.headline)
                        if connected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.subheadline)
                        }
                    }
                    Text(provider.friendlySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
