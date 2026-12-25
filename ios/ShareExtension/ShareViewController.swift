import UIKit
import SwiftUI
import UniformTypeIdentifiers
import PDFKit

/// iOS Share Extension (`Share → LambDa`) supporting Safari links, selected text, notes, and PDFs.
/// Extracts shared content cleanly on-device and hands off directly into LambDa via `lambda://share?...`.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let host = UIHostingController(rootView: ShareExtensionRootView(
            extensionContext: extensionContext,
            onOpenAppURL: { [weak self] url in
                self?.openHostApp(url: url)
            },
            onCancel: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        ))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func openHostApp(url: URL) {
        var responder: UIResponder? = self
        let openSelector = Selector(("openURL:"))
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                break
            } else if current.responds(to: openSelector) {
                current.perform(openSelector, with: url)
                break
            }
            responder = current.next
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }
}

private struct ExtractedShareItem {
    var title: String?
    var urlString: String?
    var text: String?
    var kindLabel: String
}

private struct ShareExtensionRootView: View {
    let extensionContext: NSExtensionContext?
    let onOpenAppURL: (URL) -> Void
    let onCancel: () -> Void

    @State private var loading = true
    @State private var item = ExtractedShareItem(title: nil, urlString: nil, text: nil, kindLabel: "Shared Item")
    @State private var instruction = "Summarize this clearly in plain language"

    private let quickPresets = [
        "Summarize this clearly in plain language",
        "Explain this simply",
        "Make an action checklist from this",
        "Help me write a warm, clear reply"
    ]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Preparing shared content…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    // Preview card of what was shared
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.teal)
                            Text(item.kindLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.teal)
                            Spacer()
                        }
                        if let title = item.title, !title.isEmpty {
                            Text(title)
                                .font(.headline)
                                .lineLimit(2)
                        }
                        if let urlStr = item.urlString, !urlStr.isEmpty {
                            Text(urlStr)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if let text = item.text, !text.isEmpty {
                            Text(String(text.prefix(260)))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))

                    // Editable instruction + quick family-friendly chips
                    VStack(alignment: .leading, spacing: 8) {
                        Text("What should LambDa do?")
                            .font(.subheadline.weight(.semibold))
                        TextField("Ask LambDa anything about this…", text: $instruction, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickPresets, id: \.self) { preset in
                                    Button(preset) {
                                        instruction = preset
                                    }
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.teal.opacity(0.12), in: Capsule())
                                    .foregroundStyle(.teal)
                                }
                            }
                        }
                    }

                    Spacer()

                    Button {
                        sendToLambDa()
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.right.circle.fill")
                            Text("Ask LambDa")
                                .font(.headline)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                }
            }
            .padding(18)
            .navigationTitle("Share to LambDa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                }
            }
            .task {
                await extractSharedPayload()
            }
        }
    }

    private func sendToLambDa() {
        let cleanInst = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        var combinedText = cleanInst.isEmpty ? "Help me with this:" : cleanInst
        if let t = item.text, !t.isEmpty {
            combinedText += "\n\n\(String(t.prefix(3400)))"
        }
        if let handoff = LambDaDeepLinkParser.buildShareURL(
            text: combinedText,
            urlString: item.urlString,
            title: item.title,
            autoSend: true
        ) {
            onOpenAppURL(handoff)
        } else {
            onCancel()
        }
    }

    private func extractSharedPayload() async {
        defer { loading = false }
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else { return }

        var foundTitle: String? = nil
        var foundURL: String? = nil
        var foundText: String? = nil
        var kind = "Shared Item"

        for extItem in inputItems {
            if let attrTitle = extItem.attributedTitle?.string, !attrTitle.isEmpty {
                foundTitle = attrTitle
            }
            for provider in extItem.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await loadURL(from: provider) {
                        if url.isFileURL {
                            if url.pathExtension.lowercased() == "pdf",
                               let pdf = PDFDocument(url: url) {
                                var pagesText = ""
                                for p in 0..<min(pdf.pageCount, 5) {
                                    if let s = pdf.page(at: p)?.string { pagesText += s + "\n" }
                                    if pagesText.count > 3400 { break }
                                }
                                foundTitle = url.lastPathComponent
                                foundText = pagesText.trimmingCharacters(in: .whitespacesAndNewlines)
                                kind = "PDF Document"
                            } else if let txt = try? String(contentsOf: url, encoding: .utf8) {
                                foundTitle = url.lastPathComponent
                                foundText = String(txt.prefix(3400))
                                kind = "Document"
                            }
                        } else {
                            foundURL = url.absoluteString
                            kind = "Web Link"
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                    if let url = try? await loadURL(from: provider), let pdf = PDFDocument(url: url) {
                        var pagesText = ""
                        for p in 0..<min(pdf.pageCount, 5) {
                            if let s = pdf.page(at: p)?.string { pagesText += s + "\n" }
                            if pagesText.count > 3400 { break }
                        }
                        foundTitle = url.lastPathComponent
                        foundText = pagesText.trimmingCharacters(in: .whitespacesAndNewlines)
                        kind = "PDF Document"
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let txt = try? await loadText(from: provider), !txt.isEmpty {
                        if foundText == nil {
                            foundText = txt
                            kind = "Shared Text"
                        }
                    }
                }
            }
        }

        if foundURL == nil, let t = foundText, (t.hasPrefix("http://") || t.hasPrefix("https://")), !t.contains("\n") {
            foundURL = t
            foundText = nil
            kind = "Web Link"
        }

        item = ExtractedShareItem(title: foundTitle, urlString: foundURL, text: foundText, kindLabel: kind)
    }

    private func loadURL(from provider: NSItemProvider) async throws -> URL? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { raw, err in
                if let err { cont.resume(throwing: err); return }
                if let u = raw as? URL { cont.resume(returning: u) }
                else if let s = raw as? String, let u = URL(string: s) { cont.resume(returning: u) }
                else { cont.resume(returning: nil) }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async throws -> String? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { raw, err in
                if let err { cont.resume(throwing: err); return }
                cont.resume(returning: raw as? String)
            }
        }
    }
}
