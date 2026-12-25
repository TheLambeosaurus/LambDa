import SwiftUI
import AppKit
import WebKit

// MARK: - 1. Rich Text Copy, PDF Export & Print Utilities (Everyday Family & Writing Superpowers)

@MainActor
enum DocumentExportHelper {
    /// Converts Markdown text into clean styled HTML ready for RTF copy, PDF export, or Print.
    static func markdownToHTML(title: String, markdown: String) -> String {
        let blocks = MarkdownParser.parse(markdown)
        var bodyParts: [String] = []
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        func inlineHTML(_ raw: String) -> String {
            var s = esc(raw)
            // Inline code `...`
            if let rx = try? NSRegularExpression(pattern: #"`([^`]+)`"#) {
                s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "<code>$1</code>")
            }
            // Bold **...**
            if let rx = try? NSRegularExpression(pattern: #"\*\*([^*]+)\*\*"#) {
                s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "<strong>$1</strong>")
            }
            // Italic *...*
            if let rx = try? NSRegularExpression(pattern: #"(?<!\*)\*([^*]+)\*(?!\*)"#) {
                s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "<em>$1</em>")
            }
            // Links [label](url)
            if let rx = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^\)]+)\)"#) {
                s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "<a href=\"$2\">$1</a>")
            }
            return s.replacingOccurrences(of: "\n", with: "<br>")
        }

        for b in blocks {
            switch b {
            case .heading(let lvl, let text, _):
                let tag = "h\(max(1, min(6, lvl)))"
                bodyParts.append("<\(tag)>\(inlineHTML(text))</\(tag)>")
            case .paragraph(let text, _):
                bodyParts.append("<p>\(inlineHTML(text))</p>")
            case .list(let ordered, let items, _):
                let tag = ordered ? "ol" : "ul"
                let lis = items.map { "<li>\(inlineHTML($0))</li>" }.joined()
                bodyParts.append("<\(tag)>\(lis)</\(tag)>")
            case .checklist(let items, _):
                let lis = items.map { "<li style=\"list-style:none;\">\($0.checked ? "☑" : "☐") \(inlineHTML($0.text))</li>" }.joined()
                bodyParts.append("<ul style=\"padding-left:6px;\">\(lis)</ul>")
            case .blockquote(let text, _):
                bodyParts.append("<blockquote>\(inlineHTML(text))</blockquote>")
            case .callout(let kind, let text, _):
                bodyParts.append("<div class=\"callout\"><strong>\(esc(kind.title)):</strong> \(inlineHTML(text))</div>")
            case .math(let latex, _):
                bodyParts.append("<div class=\"math\">\(esc(MathFormatter.pretty(latex)))</div>")
            case .code(_, _, let code, _):
                bodyParts.append("<pre><code>\(esc(code))</code></pre>")
            case .table(let headers, let rows, _):
                let ths = headers.map { "<th>\(inlineHTML($0))</th>" }.joined()
                let trs = rows.map { "<tr>" + $0.map { "<td>\(inlineHTML($0))</td>" }.joined() + "</tr>" }.joined()
                bodyParts.append("<table><thead><tr>\(ths)</tr></thead><tbody>\(trs)</tbody></table>")
            case .details(let summary, let inner, _):
                bodyParts.append("<p><strong>\(inlineHTML(summary))</strong><br>\(inlineHTML(inner))</p>")
            case .divider:
                bodyParts.append("<hr>")
            }
        }

        return """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>\(esc(title))</title><style>
        body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", Helvetica, Arial, sans-serif; font-size: 14px; line-height: 1.55; color: #111827; max-width: 720px; margin: 28px auto; padding: 0 18px; }
        h1, h2, h3 { margin-top: 20px; margin-bottom: 8px; }
        p { margin: 8px 0; }
        code { font-family: ui-monospace, Menlo, monospace; background: #f3f4f6; padding: 1px 4px; border-radius: 4px; font-size: 12.5px; }
        pre { background: #f8fafc; border: 1px solid #e5e7eb; padding: 10px 12px; border-radius: 8px; overflow-x: auto; }
        pre code { background: none; padding: 0; }
        blockquote { border-left: 3px solid #9ca3af; margin: 10px 0; padding: 4px 12px; color: #4b5563; }
        .callout { background: #f0fdf4; border-left: 3px solid #16a34a; padding: 10px 12px; border-radius: 6px; margin: 10px 0; }
        .math { text-align: center; font-family: Georgia, serif; font-size: 16px; padding: 10px; background: #f9fafb; border-radius: 6px; margin: 10px 0; }
        table { border-collapse: collapse; width: 100%; margin: 12px 0; font-size: 13px; }
        th, td { border: 1px solid #d1d5db; padding: 6px 10px; text-align: left; }
        th { background: #f3f4f6; font-weight: 600; }
        hr { border: none; border-top: 1px solid #e5e7eb; margin: 16px 0; }
        </style></head><body>\(bodyParts.joined(separator: "\n"))</body></html>
        """
    }

    /// Copies styled RTF + HTML + plain text to clipboard so pasting into Apple Mail, Notes, or Pages preserves formatting!
    static func copyRichText(title: String, markdown: String) {
        let html = markdownToHTML(title: title, markdown: markdown)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let htmlData = html.data(using: .utf8),
           let attr = try? NSAttributedString(
                data: htmlData,
                options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
           ),
           let rtfData = try? attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtfData, forType: .rtf)
            pb.setData(htmlData, forType: .html)
        }
        pb.setString(markdown, forType: .string)
    }

    /// Exports clean formatted Markdown/document to a paginated PDF file using offscreen WebKit PDF generation.
    static func exportPDF(title: String, markdown: String) async {
        let html = markdownToHTML(title: title, markdown: markdown)
        let panel = NSSavePanel()
        let safe = title.replacingOccurrences(of: "[^A-Za-z0-9 _-]", with: "", options: .regularExpression).prefix(40)
        panel.nameFieldStringValue = "\(safe.isEmpty ? "LambDa-Document" : String(safe)).pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let dst = panel.url else { return }

        if let pdfData = await renderHTMLToPDFData(html) {
            try? pdfData.write(to: dst, options: .atomic)
        }
    }

    static func renderHTMLToPDFData(_ html: String) async -> Data? {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 612, height: 792), configuration: cfg)

        final class Loader: NSObject, WKNavigationDelegate {
            var done: (() -> Void)?
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { let d = done; done = nil; d?() }
            func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { let d = done; done = nil; d?() }
        }
        let loader = Loader()
        wv.navigationDelegate = loader
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var resumed = false
            loader.done = { guard !resumed else { return }; resumed = true; cont.resume() }
            wv.loadHTMLString(html, baseURL: nil)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if !resumed { resumed = true; loader.done = nil; cont.resume() }
            }
        }
        try? await Task.sleep(for: .milliseconds(80))
        return try? await wv.pdf(configuration: WKPDFConfiguration())
    }

    static func printDocument(title: String, markdown: String) {
        let html = markdownToHTML(title: title, markdown: markdown)
        guard let htmlData = html.data(using: .utf8),
              let attr = try? NSAttributedString(
                data: htmlData,
                options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
              ) else { return }
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 540, height: 720))
        tv.textStorage?.setAttributedString(attr)
        let printInfo = NSPrintInfo.shared
        printInfo.topMargin = 48
        printInfo.bottomMargin = 48
        printInfo.leftMargin = 54
        printInfo.rightMargin = 54
        let op = NSPrintOperation(view: tv, printInfo: printInfo)
        op.jobTitle = title
        op.showsPrintPanel = true
        op.run()
    }
}

// MARK: - Selectable NSTextView for Writing Canvas (Tracks Highlighted Paragraph Selection for Surgical AI Rewrite!)

struct CanvasSelectableTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var selectedRange: NSRange

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let tv = NSTextView(frame: .zero)
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.isRichText = false
        tv.font = NSFont.systemFont(ofSize: 13.5)
        tv.textContainerInset = NSSize(width: 10, height: 12)
        tv.drawsBackground = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = context.coordinator
        tv.string = text
        scroll.documentView = tv
        context.coordinator.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = context.coordinator.textView else { return }
        if tv.string != text {
            let oldRange = tv.selectedRange()
            tv.string = text
            let safeLoc = min(oldRange.location, (text as NSString).length)
            tv.setSelectedRange(NSRange(location: safeLoc, length: 0))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CanvasSelectableTextView
        weak var textView: NSTextView?

        init(_ parent: CanvasSelectableTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = textView else { return }
            let r = tv.selectedRange()
            DispatchQueue.main.async {
                self.parent.selectedRange = r
            }
        }
    }
}

// MARK: - 2. Side-by-Side Collaborative Writing Canvas View (Selection Rewrite + Inline Diff + Version History + Mail)

struct WritingCanvasView: View {
    @ObservedObject var desk: Desk
    @State private var previewMode = false
    @State private var customRewrite = ""
    @State private var selectedRange = NSRange(location: 0, length: 0)
    @State private var copiedRich = false
    @State private var exportingPDF = false

    private var hasSelection: Bool { selectedRange.length > 0 }

    var body: some View {
        VStack(spacing: 0) {
            // Top Canvas Toolbar (Title + Undo/Redo Version History + Edit/Preview)
            HStack(spacing: 6) {
                Image(systemName: "doc.richtext")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Document title…", text: $desk.canvasTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()

                Button { desk.undoCanvasEdit() } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(desk.canvasUndoStack.isEmpty ? .tertiary : .secondary)
                .disabled(desk.canvasUndoStack.isEmpty)
                .help("Undo previous AI version")

                Button { desk.redoCanvasEdit() } label: {
                    Image(systemName: "arrow.uturn.forward").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(desk.canvasRedoStack.isEmpty ? .tertiary : .secondary)
                .disabled(desk.canvasRedoStack.isEmpty)
                .help("Redo version")

                Picker("", selection: $previewMode) {
                    Text("Edit").tag(false)
                    Text("Preview").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(CodexTheme.inspectorBg)

            Divider().opacity(0.6)

            // Quick AI Polish Bar (Applies to Highlighted Selection or Whole Draft!)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if hasSelection {
                        Text("Selection (\(selectedRange.length)ch):")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.blue)
                    }
                    polishPill("Warmer", icon: "heart", instruction: "Rewrite this to sound warmer, kinder, and more natural while preserving all facts.")
                    polishPill("Shorter", icon: "arrow.down.right.and.arrow.up.left", instruction: "Tighten and shorten this by ~35% while keeping every key point clear.")
                    polishPill("Fix Grammar", icon: "checkmark.circle", instruction: "Fix any spelling, grammar, or clarity issues with minimal tone changes.")
                    polishPill("More Formal", icon: "briefcase", instruction: "Polish this into a crisp, professional tone suitable for work or official email.")
                    polishPill("Simpler", icon: "lightbulb", instruction: "Rewrite this in clear, friendly, easy-to-read everyday language.")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .background(CodexTheme.subtleHover)

            // Inline Green/Red Accept/Reject Diff Review Banner when AI Proposes a Canvas Rewrite
            if let pending = desk.canvasPendingDiff {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "wand.and.stars").foregroundStyle(.blue).font(.caption)
                        Text(pending.range != nil ? "Proposed Selection Rewrite" : "Proposed Document Rewrite")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button {
                            desk.acceptCanvasPendingDiff()
                        } label: {
                            Label("Accept", systemImage: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(Color.green.opacity(0.18), in: Capsule())
                                .overlay(Capsule().stroke(Color.green.opacity(0.45), lineWidth: 1))
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.plain)

                        Button {
                            desk.rejectCanvasPendingDiff()
                        } label: {
                            Text("Reject")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Color.red.opacity(0.10), in: Capsule())
                                .overlay(Capsule().stroke(Color.red.opacity(0.32), lineWidth: 1))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                    let diffBoxes = VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: pending.original)
                            .font(.system(size: 11.5))
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                            .strikethrough()
                        Text(verbatim: pending.proposed)
                            .font(.system(size: 11.5))
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                    if pending.original.count + pending.proposed.count > 360 {
                        ScrollView { diffBoxes }
                            .frame(height: 155)
                    } else {
                        diffBoxes
                    }
                }
                .padding(10)
                .background(CodexTheme.cardBg)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(Color.blue.opacity(0.35)), alignment: .bottom)
            }

            Divider().opacity(0.5)

            // Editor or Formatted Preview
            if desk.canvasContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !previewMode {
                VStack(spacing: 12) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Writing Canvas")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Click “Canvas” on any LambDa reply — or start typing here — to highlight any paragraph, polish with inline Accept/Reject diffs, open in Apple Mail, or export PDF.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 290)
                    Button("Start Blank Document") {
                        desk.canvasTitle = "Untitled Draft"
                        desk.canvasContent = "# Draft\n\n"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if previewMode {
                ScrollView {
                    MarkdownView(text: desk.canvasContent, onOpenURL: { desk.openURLInBrowser($0) })
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                CanvasSelectableTextView(text: $desk.canvasContent, selectedRange: $selectedRange)
                    .background(CodexTheme.canvasBg)
            }

            Divider().opacity(0.6)

            // Custom Rewrite Input + Export/Mail/Print Footer
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    TextField(
                        hasSelection
                            ? "Rewrite highlighted selection (e.g. “make friendlier”)…"
                            : "Ask LambDa to edit this draft (e.g. “add a friendly closing”)…",
                        text: $customRewrite
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(hasSelection ? Color.blue.opacity(0.55) : CodexTheme.border, lineWidth: 1))
                    .disabled(desk.canvasRewriting || desk.canvasContent.isEmpty)
                    .onSubmit { runCustomRewrite() }

                    Button {
                        runCustomRewrite()
                    } label: {
                        if desk.canvasRewriting {
                            CalmSpinner(size: 12)
                        } else {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 12))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .controlSize(.small)
                    .disabled(desk.canvasRewriting || customRewrite.trimmingCharacters(in: .whitespaces).isEmpty || desk.canvasContent.isEmpty)
                    .help("Propose AI edit with Accept/Reject diff")
                }

                HStack(spacing: 7) {
                    let words = desk.canvasContent.split(whereSeparator: \.isWhitespace).count
                    Text("\(words) words")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()

                    Button {
                        AppleMailHandoff.openDraftInMail(subject: desk.canvasTitle, bodyMarkdown: desk.canvasContent)
                    } label: {
                        Label("Mail", systemImage: "envelope")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(desk.canvasContent.isEmpty)
                    .help("Open draft in Apple Mail")

                    Button {
                        DocumentExportHelper.copyRichText(title: desk.canvasTitle, markdown: desk.canvasContent)
                        copiedRich = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedRich = false }
                    } label: {
                        Label(copiedRich ? "Copied" : "Rich Copy", systemImage: copiedRich ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(desk.canvasContent.isEmpty)

                    Button {
                        exportingPDF = true
                        Task {
                            await DocumentExportHelper.exportPDF(title: desk.canvasTitle, markdown: desk.canvasContent)
                            exportingPDF = false
                        }
                    } label: {
                        Label(exportingPDF ? "Saving…" : "PDF", systemImage: "arrow.down.doc")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(desk.canvasContent.isEmpty || exportingPDF)

                    Button {
                        DocumentExportHelper.printDocument(title: desk.canvasTitle, markdown: desk.canvasContent)
                    } label: {
                        Image(systemName: "printer")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(desk.canvasContent.isEmpty)
                    .help("Print document")
                }
            }
            .padding(10)
            .background(CodexTheme.inspectorBg)
        }
    }

    private func polishPill(_ label: String, icon: String, instruction: String) -> some View {
        Button {
            desk.rewriteCanvas(instruction: instruction, selectedRange: hasSelection ? selectedRange : nil)
        } label: {
            Label(label, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(CodexTheme.cardBg, in: Capsule())
                .overlay(Capsule().stroke(CodexTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(desk.canvasRewriting || desk.canvasContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func runCustomRewrite() {
        let q = customRewrite.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        customRewrite = ""
        desk.rewriteCanvas(instruction: q, selectedRange: hasSelection ? selectedRange : nil)
    }
}

// MARK: - 3. Local Memory, Spaces & Saved Routines Manager Sheet

enum KnowledgeSheetTab: String, CaseIterable, Identifiable {
    case memory = "Memory"
    case spaces = "Spaces"
    case routines = "Routines"
    var id: String { rawValue }
}

struct KnowledgeManagerSheet: View {
    @ObservedObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State var tab: KnowledgeSheetTab = .memory

    // Memory Drafts
    @State private var newMemoryText = ""
    @State private var newMemoryCategory: MemoryCategory = .preference

    // Space Drafts
    @State private var newSpaceName = ""
    @State private var newSpaceInstructions = ""

    // Routine Drafts
    @State private var newRoutineTitle = ""
    @State private var newRoutinePrompt = ""
    @State private var newRoutineWeb = true
    @State private var newRoutineScheduled = false
    @State private var newRoutineHour = 8

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: tab == .memory ? "brain.head.profile" : (tab == .spaces ? "books.vertical.fill" : "bolt.circle.fill"))
                    .font(.title3)
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Memory, Spaces & Routines")
                        .font(.system(size: 15.5, weight: .semibold))
                    Text("100% private on your Mac · editable & deletable anytime")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $tab) {
                    ForEach(KnowledgeSheetTab.allCases) { t in Text(t.rawValue).tag(t) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
            .background(CodexTheme.sidebarBg)

            Divider().opacity(0.6)

            switch tab {
            case .memory: memoryTab
            case .spaces: spacesTab
            case .routines: routinesTab
            }
        }
        .frame(width: 720, height: 560)
        .background(CodexTheme.canvasBg)
    }

    // MARK: Memory Tab
    private var memoryTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $newMemoryCategory) {
                    ForEach(MemoryCategory.allCases) { c in Text(c.rawValue).tag(c) }
                }
                .labelsHidden()
                .frame(width: 120)

                TextField("Add a local fact (e.g. “Prefers simple explanations” or “Uses SwiftUI on macOS”)…", text: $newMemoryText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addMemory() }

                Button("Remember") { addMemory() }
                    .buttonStyle(.borderedProminent)
                    .disabled(newMemoryText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)

            Divider().opacity(0.5)

            if desk.memories.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No saved memories yet")
                        .font(.headline)
                    Text("Add preferences, family context, or coding habits here — or type `/remember …` in any chat. Everything stays locally on your Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(desk.memories) { item in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { _ in desk.toggleMemory(id: item.id) }
                                ))
                                .labelsHidden()
                                Image(systemName: item.category.icon)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.text)
                                        .font(.system(size: 13))
                                        .foregroundStyle(item.isEnabled ? .primary : .secondary)
                                    Text(item.category.rawValue)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    desk.deleteMemory(id: item.id)
                                } label: {
                                    Image(systemName: "trash").font(.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(CodexTheme.border, lineWidth: 1))
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func addMemory() {
        let t = newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        desk.addMemory(t, category: newMemoryCategory)
        newMemoryText = ""
    }

    // MARK: Spaces Tab
    private var spacesTab: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("New Space name (e.g. Home Taxes, Meal Planning, Trip to Italy)…", text: $newSpaceName)
                        .textFieldStyle(.roundedBorder)
                    Button("Create Space") {
                        let name = newSpaceName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        desk.createSpace(name: name, instructions: newSpaceInstructions)
                        newSpaceName = ""
                        newSpaceInstructions = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newSpaceName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                TextField("Optional space instructions (e.g. “Always summarize costs in a table”)…", text: $newSpaceInstructions)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            .padding(14)

            Divider().opacity(0.5)

            if desk.spaces.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No Spaces yet")
                        .font(.headline)
                    Text("Spaces hold pinned PDFs, Word docs, CSVs, and custom instructions that stay searchable across every chat inside that Space — 100% offline.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(desk.spaces) { space in
                            let isActive = desk.activeChat?.spaceID == space.id
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Image(systemName: space.icon)
                                        .foregroundStyle(isActive ? .blue : .secondary)
                                    Text(space.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                    if isActive {
                                        Text("Active in thread")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.blue.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.blue)
                                    }
                                    Spacer()
                                    Button("Add PDF / Doc / CSV…") {
                                        desk.addDocumentToSpace(spaceID: space.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)

                                    Button(isActive ? "Detach" : "Use in Thread") {
                                        desk.assignSpaceToCurrentChat(isActive ? nil : space.id)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(isActive ? .gray : .blue)
                                    .controlSize(.mini)

                                    Button(role: .destructive) {
                                        desk.deleteSpace(id: space.id)
                                    } label: {
                                        Image(systemName: "trash").font(.caption)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }

                                if !space.instructions.isEmpty {
                                    Text(space.instructions)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                if !space.documents.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(space.documents) { doc in
                                                HStack(spacing: 5) {
                                                    Image(systemName: "doc.text.magnifyingglass").font(.caption2).foregroundStyle(.blue)
                                                    Text("\(doc.name) (\(doc.chunks.count) chunks)")
                                                        .font(.system(size: 11))
                                                    Button {
                                                        desk.removeDocumentFromSpace(spaceID: space.id, docID: doc.id)
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(CodexTheme.subtleHover, in: Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(12)
                            .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isActive ? Color.blue.opacity(0.5) : CodexTheme.border, lineWidth: 1))
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    // MARK: Routines Tab
    private var routinesTab: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("Routine title (e.g. Morning Weather & News)…", text: $newRoutineTitle)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Web", isOn: $newRoutineWeb)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Toggle("Daily", isOn: $newRoutineScheduled)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    if newRoutineScheduled {
                        Picker("", selection: $newRoutineHour) {
                            ForEach(5..<23, id: \.self) { hr in Text("\(hr):00").tag(hr) }
                        }
                        .frame(width: 76)
                    }
                    Button("Save Routine") {
                        let title = newRoutineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        let body = newRoutinePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty && !body.isEmpty else { return }
                        desk.addRoutine(SavedRoutine(
                            title: title,
                            icon: newRoutineWeb ? "globe" : "bolt.fill",
                            prompt: body,
                            prefersWeb: newRoutineWeb,
                            prefersEveryday: desk.settings.experienceMode == .everyday,
                            isScheduled: newRoutineScheduled,
                            scheduleHour: newRoutineHour
                        ))
                        newRoutineTitle = ""
                        newRoutinePrompt = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newRoutineTitle.trimmingCharacters(in: .whitespaces).isEmpty || newRoutinePrompt.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                TextField("What should LambDa do when you click this routine?", text: $newRoutinePrompt)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            .padding(14)

            Divider().opacity(0.5)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(desk.routines) { r in
                        HStack(spacing: 10) {
                            Image(systemName: r.icon)
                                .font(.body)
                                .foregroundStyle(.blue)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(r.title).font(.system(size: 13, weight: .semibold))
                                    if r.isScheduled {
                                        Text("Daily \(r.scheduleHour):00")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.green.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                    if r.prefersWeb {
                                        Text("Web")
                                            .font(.caption2)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(CodexTheme.subtleHover, in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(r.prompt)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button {
                                dismiss()
                                desk.runRoutine(r)
                            } label: {
                                Label("Run", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.blue)
                            .controlSize(.small)
                            .disabled(desk.running)

                            Button(role: .destructive) {
                                desk.deleteRoutine(id: r.id)
                            } label: {
                                Image(systemName: "trash").font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
                    }
                }
                .padding(14)
            }
        }
    }
}
