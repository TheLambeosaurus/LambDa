import SwiftUI
import AppKit

// MARK: - Markdown Block AST & Code Artifact Extraction

struct ExtractedCodeBlock: Hashable, Sendable {
    var language: String
    var filename: String?
    var code: String
}

enum MarkdownBlock: Identifiable, Hashable {
    case heading(level: Int, text: String, index: Int)
    case paragraph(text: String, index: Int)
    case code(language: String, filename: String?, code: String, index: Int)
    case blockquote(text: String, index: Int)
    case list(ordered: Bool, items: [String], index: Int)
    case table(headers: [String], rows: [[String]], index: Int)
    case divider(index: Int)

    var id: Int {
        switch self {
        case .heading(_, _, let i), .paragraph(_, let i), .code(_, _, _, let i),
             .blockquote(_, let i), .list(_, _, let i), .table(_, _, let i), .divider(let i):
            return i
        }
    }
}

enum MarkdownParser {
    static func extractCodeBlocks(from markdown: String) -> [ExtractedCodeBlock] {
        parse(markdown).compactMap { block in
            if case .code(let lang, let file, let code, _) = block {
                let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return ExtractedCodeBlock(language: lang, filename: file, code: code)
            }
            return nil
        }
    }

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var blocks: [MarkdownBlock] = []
        var i = 0
        var blockIdx = 0

        func nextIndex() -> Int { defer { blockIdx += 1 }; return blockIdx }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block (``` or ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                let info = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let (lang, filename) = parseFenceInfo(info)
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    let cur = lines[i]
                    if cur.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                let joined = codeLines.joined(separator: "\n")
                let inferredFile = filename ?? inferFilenameFromFirstLine(codeLines.first)
                blocks.append(.code(language: lang, filename: inferredFile, code: joined, index: nextIndex()))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider(index: nextIndex()))
                i += 1
                continue
            }

            // Heading (# to ####)
            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(level: heading.level, text: heading.text, index: nextIndex()))
                i += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var qLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(">") {
                        var s = String(t.dropFirst())
                        if s.hasPrefix(" ") { s.removeFirst() }
                        qLines.append(s)
                        i += 1
                    } else { break }
                }
                blocks.append(.blockquote(text: qLines.joined(separator: "\n"), index: nextIndex()))
                continue
            }

            // GFM Table
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                    rows.append(splitTableRow(rowTrim))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows, index: nextIndex()))
                continue
            }

            // Unordered list
            if isUnorderedListItem(trimmed) {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if isUnorderedListItem(t) {
                        items.append(String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                        i += 1
                    } else if !t.isEmpty && lines[i].hasPrefix("  ") && !items.isEmpty {
                        items[items.count - 1] += " " + t
                        i += 1
                    } else { break }
                }
                blocks.append(.list(ordered: false, items: items, index: nextIndex()))
                continue
            }

            // Ordered list
            if let firstOrd = parseOrderedListItem(trimmed) {
                var items: [String] = [firstOrd]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let nextOrd = parseOrderedListItem(t) {
                        items.append(nextOrd)
                        i += 1
                    } else if !t.isEmpty && lines[i].hasPrefix("  ") && !items.isEmpty {
                        items[items.count - 1] += " " + t
                        i += 1
                    } else { break }
                }
                blocks.append(.list(ordered: true, items: items, index: nextIndex()))
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while i < lines.count {
                let cur = lines[i]
                let t = cur.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("```") || t.hasPrefix("~~~") || t.hasPrefix(">")
                    || parseHeading(t) != nil || isUnorderedListItem(t) || parseOrderedListItem(t) != nil
                    || t == "---" || t == "***"
                    || (t.contains("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1])) {
                    break
                }
                paraLines.append(cur)
                i += 1
            }
            if !paraLines.isEmpty {
                blocks.append(.paragraph(text: paraLines.joined(separator: "\n"), index: nextIndex()))
            } else {
                i += 1
            }
        }
        return blocks
    }

    private static func parseFenceInfo(_ info: String) -> (String, String?) {
        if info.isEmpty { return ("", nil) }
        // Support ```swift:App.swift or ```swift App.swift
        if let colon = info.firstIndex(of: ":") {
            let lang = String(info[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let file = String(info[info.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            return (lang, file.isEmpty ? nil : file)
        }
        let parts = info.split(separator: " ", maxSplits: 1)
        let lang = String(parts[0]).lowercased()
        let file = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : nil
        return (lang, file)
    }

    private static func inferFilenameFromFirstLine(_ line: String?) -> String? {
        guard let line = line?.trimmingCharacters(in: .whitespaces) else { return nil }
        for prefix in ["// ", "# ", "/* ", "-- ", "<!-- "] {
            if line.hasPrefix(prefix) {
                let rest = line.dropFirst(prefix.count)
                    .replacingOccurrences(of: "*/", with: "")
                    .replacingOccurrences(of: "-->", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if rest.count <= 60 && !rest.contains(" ") && rest.contains(".") {
                    return rest
                }
            }
        }
        return nil
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard level >= 1 && level <= 4 else { return nil }
        let idx = line.index(line.startIndex, offsetBy: level)
        guard idx < line.endIndex && line[idx] == " " else { return nil }
        return (level, String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces))
    }

    private static func isUnorderedListItem(_ line: String) -> Bool {
        (line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")) && line.count > 2
    }

    private static func parseOrderedListItem(_ line: String) -> String? {
        var idx = line.startIndex
        var digits = 0
        while idx < line.endIndex && line[idx].isNumber {
            digits += 1
            idx = line.index(after: idx)
        }
        guard digits > 0 && idx < line.endIndex && line[idx] == "." else { return nil }
        let next = line.index(after: idx)
        guard next < line.endIndex && line[next] == " " else { return nil }
        return String(line[line.index(after: next)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-") && t.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: \t")
        return t.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Native Multi-Language Syntax Highlighter

enum SyntaxHighlighter {
    private static let keywords: Set<String> = [
        // Swift / C / C++ / Rust / Go / Java / Kotlin / JS / TS / Python / SQL
        "func", "var", "let", "const", "struct", "class", "enum", "protocol", "extension", "actor",
        "import", "export", "from", "as", "return", "if", "else", "elif", "switch", "case", "default",
        "for", "while", "repeat", "in", "break", "continue", "guard", "defer", "do", "try", "catch",
        "throw", "throws", "rethrows", "async", "await", "public", "private", "fileprivate", "internal",
        "static", "final", "override", "mutating", "nonisolated", "init", "deinit", "self", "Self",
        "super", "nil", "null", "None", "true", "false", "True", "False", "def", "lambda", "with",
        "yield", "pass", "raise", "except", "finally", "and", "or", "not", "is", "function", "interface",
        "type", "implements", "extends", "new", "this", "typeof", "void", "fn", "pub", "mod", "use",
        "impl", "trait", "match", "mut", "ref", "package", "chan", "go", "select", "range", "map",
        "SELECT", "FROM", "WHERE", "JOIN", "INSERT", "INTO", "UPDATE", "DELETE", "CREATE", "TABLE",
        "ORDER", "BY", "GROUP", "LIMIT", "VALUES", "SET", "AND", "OR", "NOT", "NULL", "PRIMARY", "KEY"
    ]

    private static let numRegex = try? NSRegularExpression(pattern: #"\b(0x[0-9a-fA-F]+|\d+(\.\d+)?)\b"#)
    private static let typeRegex = try? NSRegularExpression(pattern: #"\b[A-Z][A-Za-z0-9_]*\b"#)
    private static let attrRegex = try? NSRegularExpression(pattern: #"[@#][A-Za-z_][A-Za-z0-9_]*"#)
    private static let wordRegex = try? NSRegularExpression(pattern: #"\b[A-Za-z_][A-Za-z0-9_]*\b"#)
    private static let doubleStrRegex = try? NSRegularExpression(pattern: #""(?:\\.|[^"\\\n])*""#)
    private static let singleStrRegex = try? NSRegularExpression(pattern: #"'(?:\\.|[^'\\\n])*'"#)
    private static let hashCommentRegex = try? NSRegularExpression(pattern: #"#[^\n]*"#)
    private static let sqlCommentRegex = try? NSRegularExpression(pattern: #"--[^\n]*"#)
    private static let slashCommentRegex = try? NSRegularExpression(pattern: #"(?<!:)//[^\n]*"#)
    private static let blockCommentRegex = try? NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#)

    static func highlight(_ code: String, language: String) -> AttributedString {
        let lang = language.lowercased()
        if lang == "diff" || lang == "patch" {
            return highlightDiff(code)
        }
        // Keep streaming & massive files silky smooth
        if code.utf8.count > 32_000 {
            return AttributedString(code)
        }

        let ns = NSMutableAttributedString(string: code, attributes: [
            .foregroundColor: NSColor.labelColor
        ])

        let kwColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.99, green: 0.47, blue: 0.66, alpha: 1)
                : NSColor(red: 0.65, green: 0.11, blue: 0.45, alpha: 1)
        }
        let strColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.98, green: 0.56, blue: 0.42, alpha: 1)
                : NSColor(red: 0.77, green: 0.16, blue: 0.10, alpha: 1)
        }
        let commentColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.48, green: 0.56, blue: 0.62, alpha: 1)
                : NSColor(red: 0.40, green: 0.46, blue: 0.51, alpha: 1)
        }
        let numColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.82, green: 0.75, blue: 0.42, alpha: 1)
                : NSColor(red: 0.11, green: 0.25, blue: 0.75, alpha: 1)
        }
        let typeColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.44, green: 0.85, blue: 0.78, alpha: 1)
                : NSColor(red: 0.05, green: 0.45, blue: 0.48, alpha: 1)
        }
        let attrColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.76, green: 0.62, blue: 0.98, alpha: 1)
                : NSColor(red: 0.43, green: 0.22, blue: 0.68, alpha: 1)
        }

        let fullRange = NSRange(location: 0, length: (code as NSString).length)

        applyCompiled(numRegex, color: numColor, to: ns, range: fullRange)
        applyCompiled(typeRegex, color: typeColor, to: ns, range: fullRange)
        applyCompiled(attrRegex, color: attrColor, to: ns, range: fullRange)

        if let wordRegex {
            let s = code as NSString
            for match in wordRegex.matches(in: code, range: fullRange) {
                let word = s.substring(with: match.range)
                if keywords.contains(word) {
                    ns.addAttribute(.foregroundColor, value: kwColor, range: match.range)
                }
            }
        }

        applyCompiled(doubleStrRegex, color: strColor, to: ns, range: fullRange)
        if lang == "python" || lang == "javascript" || lang == "typescript" || lang == "bash" || lang == "sh" || lang == "sql" {
            applyCompiled(singleStrRegex, color: strColor, to: ns, range: fullRange)
        }

        if lang == "python" || lang == "bash" || lang == "sh" || lang == "zsh" || lang == "yaml" || lang == "toml" || lang == "ruby" {
            applyCompiled(hashCommentRegex, color: commentColor, to: ns, range: fullRange)
        } else if lang == "sql" {
            applyCompiled(sqlCommentRegex, color: commentColor, to: ns, range: fullRange)
        } else {
            applyCompiled(slashCommentRegex, color: commentColor, to: ns, range: fullRange)
            applyCompiled(blockCommentRegex, color: commentColor, to: ns, range: fullRange)
        }

        return AttributedString(ns)
    }

    private static func highlightDiff(_ diff: String) -> AttributedString {
        let ns = NSMutableAttributedString(string: diff, attributes: [.foregroundColor: NSColor.labelColor])
        let s = diff as NSString
        var loc = 0
        while loc < s.length {
            let lineRange = s.lineRange(for: NSRange(location: loc, length: 0))
            let line = s.substring(with: lineRange)
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                ns.addAttribute(.foregroundColor, value: NSColor.systemGreen, range: lineRange)
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                ns.addAttribute(.foregroundColor, value: NSColor.systemRed, range: lineRange)
            } else if line.hasPrefix("@@") {
                ns.addAttribute(.foregroundColor, value: NSColor.systemCyan, range: lineRange)
            } else if line.hasPrefix("+++") || line.hasPrefix("---") {
                ns.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: lineRange)
            }
            loc = NSMaxRange(lineRange)
        }
        return AttributedString(ns)
    }

    private static func applyCompiled(_ regex: NSRegularExpression?, color: NSColor, to ns: NSMutableAttributedString, range: NSRange) {
        guard let regex else { return }
        for m in regex.matches(in: ns.string, range: range) {
            ns.addAttribute(.foregroundColor, value: color, range: m.range)
        }
    }
}

// MARK: - SwiftUI Rich Markdown Renderer

struct MarkdownView: View {
    let text: String
    var onOpenCodeInOutput: ((String, String?, String) -> Void)? = nil

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block {
                case .heading(let level, let content, _):
                    inlineText(content)
                        .font(headingFont(level))
                        .padding(.top, level <= 2 ? 6 : 2)

                case .paragraph(let content, _):
                    inlineText(content)
                        .font(.system(size: 14.5))
                        .lineSpacing(4)

                case .code(let lang, let filename, let code, _):
                    CodeBlockCard(
                        language: lang,
                        filename: filename,
                        code: code,
                        onOpenInOutput: onOpenCodeInOutput
                    )

                case .blockquote(let content, _):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.teal.opacity(0.65))
                            .frame(width: 3)
                        inlineText(content)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                    }
                    .padding(.vertical, 2)

                case .list(let ordered, let items, _):
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(ordered ? "\(idx + 1)." : "•")
                                    .font(.system(size: 14, weight: .semibold, design: ordered ? .monospaced : .default))
                                    .foregroundStyle(.teal)
                                    .frame(minWidth: ordered ? 20 : 10, alignment: .trailing)
                                inlineText(item)
                                    .font(.system(size: 14.5))
                                    .lineSpacing(3)
                            }
                        }
                    }

                case .table(let headers, let rows, _):
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                                    inlineText(h)
                                        .font(.system(size: 13, weight: .semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .frame(minWidth: 96, alignment: .leading)
                                }
                            }
                            .background(Color.primary.opacity(0.06))
                            Divider()
                            ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                                HStack(spacing: 0) {
                                    ForEach(0..<max(headers.count, row.count), id: \.self) { cIdx in
                                        inlineText(cIdx < row.count ? row[cIdx] : "")
                                            .font(.system(size: 13))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .frame(minWidth: 96, alignment: .leading)
                                    }
                                }
                                .background(rIdx % 2 == 1 ? Color.primary.opacity(0.025) : Color.clear)
                                if rIdx < rows.count - 1 { Divider() }
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                case .divider:
                    Divider().padding(.vertical, 4)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .system(size: 20, weight: .bold)
        case 2: return .system(size: 17.5, weight: .semibold)
        case 3: return .system(size: 15.5, weight: .semibold)
        default: return .system(size: 14.5, weight: .semibold)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        if let attr = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attr)
        }
        return Text(verbatim: raw)
    }
}

struct CodeBlockCard: View {
    let language: String
    let filename: String?
    let code: String
    var onOpenInOutput: ((String, String?, String) -> Void)? = nil
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.teal)
                Text(filename ?? (language.isEmpty ? "code" : language))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if filename != nil && !language.isEmpty {
                    Text(language)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let onOpenInOutput {
                    Button {
                        onOpenInOutput(language, filename, code)
                    } label: {
                        Label("Open Drawer", systemImage: "sidebar.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.teal)
                    .help("Inspect or run in right Code Drawer")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? .teal : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.05))

            Divider()

            ScrollView(.horizontal, showsIndicators: true) {
                Text(SyntaxHighlighter.highlight(code, language: language))
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(3)
                    .padding(12)
                    .textSelection(.enabled)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12), lineWidth: 1))
    }
}
