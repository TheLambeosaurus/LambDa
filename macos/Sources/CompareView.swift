import SwiftUI

struct CompareArenaView: View {
    @ObservedObject var desk: Desk

    var body: some View {
        VStack(spacing: 0) {
            // Arena Header Bar (Model A vs Model B) — scrollable so it never constrains window min width
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Label("Compare", systemImage: "rectangle.split.2x1")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text("A:")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        modelMenu(selection: Binding(
                            get: { desk.settings.selectedModel },
                            set: { desk.selectedModel = $0 }
                        ))

                        Text("vs")
                            .font(.caption)
                            .foregroundStyle(.tertiary)

                        Text("B:")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        modelMenu(selection: $desk.compareModelB)
                    }
                }

                if !desk.comparePrompt.isEmpty {
                    Button("Clear") { desk.clearCompare() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                Button {
                    desk.compareMode = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Exit Compare Mode")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(CodexTheme.inspectorBg)

            Divider().opacity(0.6)

            if desk.comparePrompt.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Side-by-Side Model Comparison")
                        .font(.headline)
                    Text("Send one prompt below to compare two models side by side (any mix of Offline Ollama and Free Online models), then click Keep Winner to add the best reply to your chat.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Prompt:")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text(desk.comparePrompt)
                            .font(.system(size: 12.5))
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.03))

                    Divider()

                    GeometryReader { geo in
                        if geo.size.width < 540 {
                            VStack(spacing: 0) {
                                slotColumn(label: "Model A", slot: desk.compareSlotA)
                                Divider()
                                slotColumn(label: "Model B", slot: desk.compareSlotB)
                            }
                        } else {
                            HStack(spacing: 0) {
                                slotColumn(label: "Model A", slot: desk.compareSlotA)
                                Divider()
                                slotColumn(label: "Model B", slot: desk.compareSlotB)
                            }
                        }
                    }
                }
            }
        }
    }

    private func modelMenu(selection: Binding<String>) -> some View {
        let all = desk.allSelectableModels()
        return Menu {
            let offline = all.filter { !$0.isCloud }
            let online = all.filter { $0.isCloud }
            if !offline.isEmpty {
                Section("Private · On-Device") {
                    ForEach(offline, id: \.id) { item in
                        Button {
                            selection.wrappedValue = item.id
                        } label: {
                            if item.id == selection.wrappedValue { Image(systemName: "checkmark") }
                            Text(item.label)
                        }
                    }
                }
            }
            if !online.isEmpty {
                Section("Free Online · Cloud") {
                    ForEach(online, id: \.id) { item in
                        let badge = desk.privacyTier(forModelID: item.id).compactBadge
                        Button {
                            selection.wrappedValue = item.id
                        } label: {
                            if item.id == selection.wrappedValue { Image(systemName: "checkmark") }
                            Text("\(item.label) [\(badge)]")
                        }
                    }
                }
            }
        } label: {
            Text(desk.displayName(forModelID: selection.wrappedValue))
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 150, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(desk.compareRunning)
    }

    private func slotColumn(label: String, slot: CompareSlot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 10.5, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(CodexTheme.elevatedBg, in: Capsule())
                    .foregroundStyle(.primary)
                Text(slot.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if slot.running {
                    ProgressView().controlSize(.mini)
                } else if let tps = slot.tokensPerSecond {
                    Text(String(format: "%.1f tok/s", tps))
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.025))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let err = slot.error {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if !slot.thinking.isEmpty {
                        ThinkingDisclosureView(thinking: slot.thinking, isLive: slot.running && slot.content.isEmpty)
                    }
                    if !slot.content.isEmpty {
                        MarkdownView(text: slot.content)
                    } else if slot.running {
                        Text("Waiting for response…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !slot.running && !slot.content.isEmpty {
                Divider()
                HStack {
                    Spacer()
                    Button {
                        desk.keepCompareWinner(slot)
                    } label: {
                        Label("Keep \(label) in Chat", systemImage: "checkmark")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(CodexTheme.primaryActionBg, in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(CodexTheme.primaryActionFg)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(Color.primary.opacity(0.02))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
