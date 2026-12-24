import SwiftUI
import UIKit

enum IOSMarkdownBlock: Identifiable {
    case heading(Int, String, Int)
    case paragraph(String, Int)
    case code(String, String, Int)
    case list(Bool, [String], Int)
    case quote(String, Int)
    case divider(Int)

    var id: Int {
        switch self {
        case .heading(_, _, let i), .paragraph(_, let i), .code(_, _, let i),
             .list(_, _, let i), .quote(_, let i), .divider(let i): return i
        }
    }
}

struct IOSMarkdownView: View {
    let text: String
    let fontSize: CGFloat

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
                    IOSCodeCard(language: lang, code: code)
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
                out.append(.quote(qLines.joined(separator: "\n"), next()))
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
                if s.isEmpty || s.hasPrefix("```") || s.hasPrefix("~~~") || s == "---" || s == "***" || s == "___" || parseHeading(s) != nil || s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("• ") || s.hasPrefix(">") || parseOrderedItem(s) != nil {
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
