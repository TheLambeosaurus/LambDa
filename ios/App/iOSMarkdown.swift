import SwiftUI
import UIKit

enum IOSCalloutKind: String {
    case note = "NOTE", tip = "TIP", important = "IMPORTANT", warning = "WARNING", caution = "CAUTION"
    var title: String {
        switch self {
        case .note: return "Note"
        case .tip: return "Tip"
        case .important: return "Important"
        case .warning: return "Warning"
        case .caution: return "Caution"
        }
    }
    var icon: String {
        switch self {
        case .note: return "info.circle.fill"
        case .tip: return "lightbulb.fill"
        case .important: return "exclamationmark.bubble.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .caution: return "octagon.fill"
        }
    }
    var color: Color {
        switch self {
        case .note: return .blue
        case .tip: return .green
        case .important: return .purple
        case .warning: return .orange
        case .caution: return .red
        }
    }
}

struct IOSChecklistItem: Hashable {
    var checked: Bool
    var text: String
}

enum IOSMarkdownBlock: Identifiable {
    case heading(Int, String, Int)
    case paragraph(String, Int)
    case code(String, String, Int)
    case list(Bool, [String], Int)
    case checklist([IOSChecklistItem], Int)
    case quote(String, Int)
    case callout(IOSCalloutKind, String, Int)
    case math(String, Int)
    case divider(Int)

    var id: Int {
        switch self {
        case .heading(_, _, let i), .paragraph(_, let i), .code(_, _, let i),
             .list(_, _, let i), .checklist(_, let i), .quote(_, let i),
             .callout(_, _, let i), .math(_, let i), .divider(let i): return i
        }
    }
}

struct IOSMarkdownView: View {
    let text: String
    let fontSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(parse(text)) { block in
                switch block {
                case .heading(let level, let content, _):
                    inline(content)
                        .font(.system(size: fontSize + (level == 1 ? 5 : (level == 2 ? 3 : 1.5)), weight: .bold))
                        .padding(.top, 4)
                case .paragraph(let content, _):
                    inline(content)
                        .font(.system(size: fontSize))
                        .lineSpacing(4)
                case .quote(let content, _):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.teal.opacity(0.7)).frame(width: 3)
                        inline(content).font(.system(size: fontSize - 0.5)).foregroundStyle(.secondary)
                    }
                case .callout(let kind, let content, _):
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: kind.icon).font(.caption).foregroundStyle(kind.color)
                            Text(kind.title).font(.system(size: fontSize - 1, weight: .semibold)).foregroundStyle(kind.color)
                        }
                        if !content.isEmpty {
                            inline(content).font(.system(size: fontSize - 0.5)).lineSpacing(3)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(kind.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(kind.color.opacity(0.28), lineWidth: 1))
                case .math(let formula, _):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(formula)
                            .font(.system(size: fontSize + 1, design: .serif))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                case .checklist(let items, _):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: item.checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: fontSize - 1))
                                    .foregroundStyle(item.checked ? .teal : .secondary)
                                inline(item.text)
                                    .font(.system(size: fontSize))
                                    .foregroundStyle(item.checked ? .secondary : .primary)
                                    .strikethrough(item.checked)
                            }
                        }
                    }
                case .list(let ordered, let items, _):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(ordered ? "\(idx + 1)." : "•")
                                    .font(.system(size: fontSize, weight: .semibold))
                                    .foregroundStyle(.teal)
                                inline(item)
                                    .font(.system(size: fontSize))
                                    .lineSpacing(3)
                            }
                        }
                    }
                case .code(let lang, let code, _):
                    let lowLang = lang.lowercased()
                    if lowLang == "svg" || (lowLang.isEmpty && code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<svg")) {
                        IOSRenderedSVGView(svg: code, title: "Illustration", badge: "SVG", rawSource: code)
                    } else if lowLang == "mermaid", let svg = SharedVisualCore.renderMermaidToSVG(code, darkMode: colorScheme == .dark) {
                        IOSRenderedSVGView(svg: svg, title: "Diagram", badge: "Diagram", rawSource: code)
                    } else if lowLang == "chart", let spec = SharedChartSpec.parse(code) {
                        IOSInlineChartCard(spec: spec, rawJSON: code)
                    } else {
                        IOSCodeCard(language: lang, code: code)
                    }
                case .divider:
                    Divider().padding(.vertical, 4)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func inline(_ raw: String) -> Text {
        if let attr = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
        }
        return Text(verbatim: raw)
    }

    private func parse(_ md: String) -> [IOSMarkdownBlock] {
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var out: [IOSMarkdownBlock] = []
        var i = 0, idx = 0
        func next() -> Int { defer { idx += 1 }; return idx }

        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t.isEmpty { i += 1; continue }

            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                let fence = t.hasPrefix("```") ? "```" : "~~~"
                let lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                i += 1
                var buf: [String] = []
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { i += 1; break }
                    buf.append(lines[i]); i += 1
                }
                out.append(.code(lang, buf.joined(separator: "\n"), next()))
                continue
            }
            if t.hasPrefix("$$") {
                if t.count > 4 && t.hasSuffix("$$") {
                    let inner = String(t.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                    out.append(.math(inner, next()))
                    i += 1
                    continue
                }
                i += 1
                var buf: [String] = []
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("$$") { i += 1; break }
                    buf.append(lines[i]); i += 1
                }
                out.append(.math(buf.joined(separator: "\n"), next()))
                continue
            }
            if t == "---" || t == "***" || t == "___" { out.append(.divider(next())); i += 1; continue }
            if let heading = parseHeading(t) { out.append(.heading(heading.level, heading.text, next())); i += 1; continue }
            if t.hasPrefix(">") {
                var qLines: [String] = []
                while i < lines.count {
                    let s = lines[i].trimmingCharacters(in: .whitespaces)
                    if s.hasPrefix(">") {
                        var body = String(s.dropFirst())
                        if body.hasPrefix(" ") { body.removeFirst() }
                        qLines.append(body)
                        i += 1
                    } else { break }
                }
                if let first = qLines.first, first.hasPrefix("[!"), let close = first.firstIndex(of: "]") {
                    let tag = String(first[first.index(first.startIndex, offsetBy: 2)..<close]).uppercased()
                    if let kind = IOSCalloutKind(rawValue: tag) {
                        let tail = String(first[first.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                        let rest = (tail.isEmpty ? [] : [tail]) + Array(qLines.dropFirst())
                        out.append(.callout(kind, rest.joined(separator: "\n"), next()))
                        continue
                    }
                }
                out.append(.quote(qLines.joined(separator: "\n"), next()))
                continue
            }

            if parseChecklistItem(t) != nil {
                var items: [IOSChecklistItem] = []
                while i < lines.count {
                    let s = lines[i].trimmingCharacters(in: .whitespaces)
                    if let item = parseChecklistItem(s) {
                        items.append(item)
                        i += 1
                    } else { break }
                }
                out.append(.checklist(items, next()))
                continue
            }

            if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("• ") {
                var items: [String] = []
                while i < lines.count {
                    let s = lines[i].trimmingCharacters(in: .whitespaces)
                    if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("• ") {
                        items.append(String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                        i += 1
                    } else { break }
                }
                out.append(.list(false, items, next()))
                continue
            }

            if let firstOrd = parseOrderedItem(t) {
                var items: [String] = [firstOrd]
                i += 1
                while i < lines.count {
                    let s = lines[i].trimmingCharacters(in: .whitespaces)
                    if let nextOrd = parseOrderedItem(s) {
                        items.append(nextOrd)
                        i += 1
                    } else { break }
                }
                out.append(.list(true, items, next()))
                continue
            }

            var para: [String] = []
            while i < lines.count {
                let s = lines[i].trimmingCharacters(in: .whitespaces)
                if s.isEmpty || s.hasPrefix("```") || s.hasPrefix("~~~") || s.hasPrefix("$$") || s == "---" || s == "***" || s == "___" || parseHeading(s) != nil || parseChecklistItem(s) != nil || s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("• ") || s.hasPrefix(">") || parseOrderedItem(s) != nil {
                    break
                }
                para.append(lines[i]); i += 1
            }
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"), next())) }
            else { i += 1 }
        }
        return out
    }

    private func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard level >= 1 && level <= 6 else { return nil }
        let idx = line.index(line.startIndex, offsetBy: level)
        guard idx < line.endIndex && line[idx] == " " else { return nil }
        return (level, String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces))
    }

    private func parseChecklistItem(_ line: String) -> IOSChecklistItem? {
        for p in ["- [x] ", "- [X] ", "* [x] ", "* [X] "] {
            if line.hasPrefix(p) {
                return IOSChecklistItem(checked: true, text: String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces))
            }
        }
        for p in ["- [ ] ", "* [ ] "] {
            if line.hasPrefix(p) {
                return IOSChecklistItem(checked: false, text: String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private func parseOrderedItem(_ line: String) -> String? {
        var idx = line.startIndex
        var digits = 0
        while idx < line.endIndex && line[idx].isNumber {
            digits += 1
            idx = line.index(after: idx)
        }
        guard digits > 0, idx < line.endIndex, line[idx] == "." else { return nil }
        let afterDot = line.index(after: idx)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        return String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
    }
}

struct IOSCodeCard: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption.monospaced().bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(copied ? .teal : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(verbatim: code)
                    .font(.system(size: 13.5, design: .monospaced))
                    .padding(12)
                    .textSelection(.enabled)
            }
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }
}
