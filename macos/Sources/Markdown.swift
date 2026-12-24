import SwiftUI
import AppKit

// MARK: - Pure SwiftUI Lightweight Spinner (Avoids macOS 26 AppKitProgressView/LazyVStack Layout Storms)

struct CalmSpinner: View {
    var size: CGFloat = 12
    var lineWidth: CGFloat = 1.6
    var tint: Color = .secondary
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.08, to: 0.78)
            .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
            .accessibilityLabel("Loading")
    }
}

// MARK: - Bounded Render Cache (Avoids Re-Parsing Markdown & Re-Allocating NSDataDetector on Every Keystroke)

final class MarkdownRenderCache: @unchecked Sendable {
    static let shared = MarkdownRenderCache()
    private final class BlocksBox: NSObject {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }
    private let blockCache = NSCache<NSString, BlocksBox>()
    private let proseCache = NSCache<NSString, NSAttributedString>()
    private let userTextCache = NSCache<NSString, NSAttributedString>()
    private let codeCache = NSCache<NSString, NSAttributedString>()

    private init() {
        blockCache.countLimit = 250
        proseCache.countLimit = 250
        userTextCache.countLimit = 250
        codeCache.countLimit = 200
    }

    func blocks(for markdown: String, compute: () -> [MarkdownBlock]) -> [MarkdownBlock] {
        let key = markdown as NSString
        if let hit = blockCache.object(forKey: key) { return hit.blocks }
        let parsed = compute()
        blockCache.setObject(BlocksBox(parsed), forKey: key)
        return parsed
    }

    func prose(forKey key: String, compute: () -> NSAttributedString) -> NSAttributedString {
        let nsKey = key as NSString
        if let hit = proseCache.object(forKey: nsKey) { return hit }
        let built = compute()
        proseCache.setObject(built, forKey: nsKey)
        return built
    }

    func userText(forKey key: String, compute: () -> NSAttributedString) -> NSAttributedString {
        let nsKey = key as NSString
        if let hit = userTextCache.object(forKey: nsKey) { return hit }
        let built = compute()
        userTextCache.setObject(built, forKey: nsKey)
        return built
    }

    func highlightedCode(forKey key: String, compute: () -> NSAttributedString) -> NSAttributedString {
        let nsKey = key as NSString
        if let hit = codeCache.object(forKey: nsKey) { return hit }
        let built = compute()
        codeCache.setObject(built, forKey: nsKey)
        return built
    }
}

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
    case callout(kind: CalloutKind, text: String, index: Int)
    case math(latex: String, index: Int)
    case checklist(items: [ChecklistItem], index: Int)
    case details(summary: String, body: String, index: Int)
    case list(ordered: Bool, items: [String], index: Int)
    case table(headers: [String], rows: [[String]], index: Int)
    case divider(index: Int)

    var id: Int {
        switch self {
        case .heading(_, _, let i), .paragraph(_, let i), .code(_, _, _, let i),
             .blockquote(_, let i), .callout(_, _, let i), .math(_, let i),
             .checklist(_, let i), .details(_, _, let i),
             .list(_, _, let i), .table(_, _, let i), .divider(let i):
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
        MarkdownRenderCache.shared.blocks(for: markdown) {
            parseUncached(markdown)
        }
    }

    private static func parseUncached(_ markdown: String) -> [MarkdownBlock] {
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

            // Collapsible <details><summary>...</summary>...</details>
            if trimmed.lowercased().hasPrefix("<details") {
                var detailLines: [String] = [line]
                i += 1
                var foundClose = trimmed.lowercased().contains("</details>")
                while i < lines.count && !foundClose {
                    let cur = lines[i]
                    detailLines.append(cur)
                    if cur.lowercased().contains("</details>") { foundClose = true }
                    i += 1
                }
                let joined = detailLines.joined(separator: "\n")
                var summary = "Details"
                var body = joined
                if let sStart = joined.range(of: "<summary>", options: .caseInsensitive),
                   let sEnd = joined.range(of: "</summary>", options: .caseInsensitive),
                   sStart.upperBound <= sEnd.lowerBound {
                    summary = String(joined[sStart.upperBound..<sEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let afterSummary = String(joined[sEnd.upperBound...])
                    if let dEnd = afterSummary.range(of: "</details>", options: [.caseInsensitive, .backwards]) {
                        body = String(afterSummary[..<dEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        body = afterSummary.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                blocks.append(.details(summary: summary.isEmpty ? "Details" : summary, body: body, index: nextIndex()))
                continue
            }

            // Display Math Block: $$ ... $$ or \[ ... \]
            if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                let isBracket = trimmed.hasPrefix("\\[")
                let closeTok = isBracket ? "\\]" : "$$"
                let afterOpen = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !afterOpen.isEmpty && afterOpen.hasSuffix(closeTok) && afterOpen.count >= closeTok.count {
                    let expr = String(afterOpen.dropLast(closeTok.count)).trimmingCharacters(in: .whitespaces)
                    blocks.append(.math(latex: expr, index: nextIndex()))
                    i += 1
                    continue
                }
                var mathLines: [String] = []
                if !afterOpen.isEmpty { mathLines.append(afterOpen) }
                i += 1
                while i < lines.count {
                    let curTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    if curTrim == closeTok {
                        i += 1
                        break
                    } else if curTrim.hasSuffix(closeTok) {
                        mathLines.append(String(curTrim.dropLast(closeTok.count)))
                        i += 1
                        break
                    }
                    mathLines.append(lines[i])
                    i += 1
                }
                blocks.append(.math(latex: mathLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines), index: nextIndex()))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider(index: nextIndex()))
                i += 1
                continue
            }

            // Heading (# to ######)
            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(level: heading.level, text: heading.text, index: nextIndex()))
                i += 1
                continue
            }

            // Blockquote OR GitHub-Style Alert Callout (> [!NOTE], > [!TIP], > [!IMPORTANT], > [!WARNING], > [!CAUTION])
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
                if let firstLine = qLines.first, let callout = parseCalloutHeader(firstLine) {
                    let rest = Array(qLines.dropFirst())
                    var bodyParts: [String] = []
                    if !callout.remainder.isEmpty { bodyParts.append(callout.remainder) }
                    bodyParts.append(contentsOf: rest)
                    blocks.append(.callout(kind: callout.kind, text: bodyParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), index: nextIndex()))
                } else {
                    blocks.append(.blockquote(text: qLines.joined(separator: "\n"), index: nextIndex()))
                }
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

            // Task Checklist (- [x] / - [ ])
            if let firstCheck = parseChecklistItem(trimmed) {
                var items: [ChecklistItem] = [firstCheck]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let nextCheck = parseChecklistItem(t) {
                        items.append(nextCheck)
                        i += 1
                    } else { break }
                }
                blocks.append(.checklist(items: items, index: nextIndex()))
                continue
            }

            // Unordered list
            if isUnorderedListItem(trimmed) {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if parseChecklistItem(t) != nil { break }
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
                    || t.hasPrefix("$$") || t.hasPrefix("\\[") || t.lowercased().hasPrefix("<details")
                    || parseHeading(t) != nil || parseChecklistItem(t) != nil || isUnorderedListItem(t) || parseOrderedListItem(t) != nil
                    || t == "---" || t == "***" || t == "___"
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
        guard level >= 1 && level <= 6 else { return nil }
        let idx = line.index(line.startIndex, offsetBy: level)
        guard idx < line.endIndex && line[idx] == " " else { return nil }
        return (level, String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces))
    }

    private static func parseCalloutHeader(_ line: String) -> (kind: CalloutKind, remainder: String)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        for kind in [CalloutKind.note, .tip, .important, .warning, .caution] {
            let tag = "[!\(kind.rawValue)]"
            if t.uppercased().hasPrefix(tag) {
                let rem = String(t.dropFirst(tag.count)).trimmingCharacters(in: .whitespaces)
                return (kind, rem)
            }
        }
        return nil
    }

    private static func parseChecklistItem(_ line: String) -> ChecklistItem? {
        guard line.hasPrefix("- [") || line.hasPrefix("* [") else { return nil }
        let rest = String(line.dropFirst(2))
        if rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") {
            return ChecklistItem(checked: true, text: String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces))
        }
        if rest.hasPrefix("[ ] ") {
            return ChecklistItem(checked: false, text: String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces))
        }
        return nil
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

        var stringRanges: [NSRange] = []
        stringRanges.append(contentsOf: applyCompiledAndCollect(doubleStrRegex, color: strColor, to: ns, range: fullRange))
        if lang == "python" || lang == "javascript" || lang == "typescript" || lang == "bash" || lang == "sh" || lang == "sql" || lang == "ruby" {
            stringRanges.append(contentsOf: applyCompiledAndCollect(singleStrRegex, color: strColor, to: ns, range: fullRange))
        }

        if lang == "python" || lang == "bash" || lang == "sh" || lang == "zsh" || lang == "yaml" || lang == "toml" || lang == "ruby" {
            applyCompiledOutside(hashCommentRegex, color: commentColor, to: ns, range: fullRange, excluded: stringRanges)
        } else if lang == "sql" {
            applyCompiledOutside(sqlCommentRegex, color: commentColor, to: ns, range: fullRange, excluded: stringRanges)
        } else {
            applyCompiledOutside(slashCommentRegex, color: commentColor, to: ns, range: fullRange, excluded: stringRanges)
            applyCompiledOutside(blockCommentRegex, color: commentColor, to: ns, range: fullRange, excluded: stringRanges)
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

    private static func applyCompiledAndCollect(_ regex: NSRegularExpression?, color: NSColor, to ns: NSMutableAttributedString, range: NSRange) -> [NSRange] {
        guard let regex else { return [] }
        var ranges: [NSRange] = []
        for m in regex.matches(in: ns.string, range: range) {
            ns.addAttribute(.foregroundColor, value: color, range: m.range)
            ranges.append(m.range)
        }
        return ranges
    }

    private static func applyCompiledOutside(_ regex: NSRegularExpression?, color: NSColor, to ns: NSMutableAttributedString, range: NSRange, excluded: [NSRange]) {
        guard let regex else { return }
        for m in regex.matches(in: ns.string, range: range) {
            let insideString = excluded.contains { ex in
                m.range.location >= ex.location && m.range.location < NSMaxRange(ex)
            }
            if !insideString {
                ns.addAttribute(.foregroundColor, value: color, range: m.range)
            }
        }
    }
}

// MARK: - Native AppKit Selectable Rich Text (Full Multi-Paragraph Drag-Select & Copy)

private enum MarkdownSegment: Identifiable {
    case prose(id: Int, blocks: [MarkdownBlock])
    case code(id: Int, language: String, filename: String?, code: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case callout(id: Int, kind: CalloutKind, text: String)
    case math(id: Int, latex: String)
    case checklist(id: Int, items: [ChecklistItem])
    case details(id: Int, summary: String, body: String)

    var id: Int {
        switch self {
        case .prose(let i, _), .code(let i, _, _, _), .table(let i, _, _),
             .callout(let i, _, _), .math(let i, _), .checklist(let i, _), .details(let i, _, _):
            return i
        }
    }
}

enum MarkdownAttributedBuilder {
    // Reuse a single NSDataDetector across the entire process instead of constructing one per paragraph per keystroke!
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func buildProse(from blocks: [MarkdownBlock]) -> NSAttributedString {
        let cacheKey = blocks.map { block -> String in
            switch block {
            case .heading(let l, let t, _): return "h\(l):\(t)"
            case .paragraph(let t, _): return "p:\(t)"
            case .blockquote(let t, _): return "q:\(t)"
            case .list(let o, let items, _): return "l\(o ? 1 : 0):\(items.joined(separator: "\u{001F}"))"
            case .divider: return "div"
            case .code, .table, .callout, .math, .checklist, .details: return ""
            }
        }.joined(separator: "\u{001E}")
        return MarkdownRenderCache.shared.prose(forKey: cacheKey) {
            buildProseUncached(from: blocks)
        }
    }

    private static func buildProseUncached(from blocks: [MarkdownBlock]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (idx, block) in blocks.enumerated() {
            if idx > 0 {
                result.append(NSAttributedString(string: "\n"))
            }
            switch block {
            case .heading(let level, let text, _):
                let size: CGFloat = switch level {
                case 1: 20
                case 2: 17.5
                case 3: 15.5
                default: 14.5
                }
                let weight: NSFont.Weight = level == 1 ? .bold : .semibold
                let para = NSMutableParagraphStyle()
                para.paragraphSpacingBefore = idx == 0 ? 0 : (level <= 2 ? 12 : 8)
                para.paragraphSpacing = 5
                para.lineSpacing = 2
                result.append(renderInline(text, fontSize: size, baseWeight: weight, color: .labelColor, paragraphStyle: para))

            case .paragraph(let text, _):
                let para = NSMutableParagraphStyle()
                para.paragraphSpacing = 8
                para.lineSpacing = 4
                result.append(renderInline(text, fontSize: 14.5, baseWeight: .regular, color: .labelColor, paragraphStyle: para))

            case .blockquote(let text, _):
                let para = NSMutableParagraphStyle()
                para.firstLineHeadIndent = 14
                para.headIndent = 14
                para.paragraphSpacing = 8
                para.lineSpacing = 3.5
                let prefixed = "▎ " + text.replacingOccurrences(of: "\n", with: "\n▎ ")
                result.append(renderInline(prefixed, fontSize: 14, baseWeight: .regular, color: .secondaryLabelColor, paragraphStyle: para))

            case .list(let ordered, let items, _):
                for (itemIdx, item) in items.enumerated() {
                    if itemIdx > 0 {
                        result.append(NSAttributedString(string: "\n"))
                    }
                    let para = NSMutableParagraphStyle()
                    para.firstLineHeadIndent = 6
                    para.headIndent = ordered ? 28 : 22
                    para.paragraphSpacing = (itemIdx == items.count - 1) ? 8 : 4
                    para.lineSpacing = 3.5

                    let bulletStr = ordered ? "\(itemIdx + 1).  " : "•  "
                    let bulletFont: NSFont = ordered
                        ? NSFont.monospacedSystemFont(ofSize: 13.5, weight: .semibold)
                        : NSFont.systemFont(ofSize: 14.5, weight: .bold)
                    result.append(NSAttributedString(string: bulletStr, attributes: [
                        .font: bulletFont,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: para
                    ]))
                    result.append(renderInline(item, fontSize: 14.5, baseWeight: .regular, color: .labelColor, paragraphStyle: para))
                }

            case .divider:
                let para = NSMutableParagraphStyle()
                para.paragraphSpacingBefore = 4
                para.paragraphSpacing = 8
                result.append(NSAttributedString(string: "────────────────────────", attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.separatorColor,
                    .paragraphStyle: para
                ]))

            case .code, .table, .callout, .math, .checklist, .details:
                break
            }
        }
        return result
    }

    static func buildPlainUserText(_ text: String, fontSize: CGFloat = 14.5) -> NSAttributedString {
        let key = "\(Int(fontSize * 10)):\(text)"
        return MarkdownRenderCache.shared.userText(forKey: key) {
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 3.5
            let ns = NSMutableAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: para
            ])
            if let detector = linkDetector {
                let full = NSRange(location: 0, length: (text as NSString).length)
                for match in detector.matches(in: text, range: full) {
                    if let url = match.url, url.scheme == "http" || url.scheme == "https" {
                        ns.addAttributes([
                            .link: url,
                            .foregroundColor: NSColor.linkColor,
                            .underlineStyle: NSUnderlineStyle.single.rawValue
                        ], range: match.range)
                    }
                }
            }
            return ns
        }
    }

    static func renderInline(
        _ raw: String,
        fontSize: CGFloat,
        baseWeight: NSFont.Weight,
        color: NSColor,
        paragraphStyle: NSParagraphStyle
    ) -> NSAttributedString {
        let baseFont = NSFont.systemFont(ofSize: fontSize, weight: baseWeight)
        // Render clean inline LaTeX ($...$ or \(...\)) without touching prices like $100
        let processedRaw = formatInlineMathTokens(raw)
        guard let parsed = try? AttributedString(
            markdown: processedRaw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return NSAttributedString(string: processedRaw, attributes: [
                .font: baseFont,
                .foregroundColor: color,
                .paragraphStyle: paragraphStyle
            ])
        }

        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let slice = String(parsed[run.range].characters)
            var attrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: color,
                .paragraphStyle: paragraphStyle
            ]

            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: max(11.5, fontSize - 1.5), weight: .medium)
                attrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.07)
            } else {
                var font = baseFont
                if intent.contains(.stronglyEmphasized) {
                    font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
                }
                if intent.contains(.emphasized) {
                    font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                }
                attrs[.font] = font
            }

            if intent.contains(.strikethrough) {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }

            if let link = run.link {
                attrs[.link] = link
                attrs[.foregroundColor] = NSColor.linkColor
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }

            out.append(NSAttributedString(string: slice, attributes: attrs))
        }

        // Also linkify bare https:// URLs that weren't wrapped in markdown link syntax
        if let detector = linkDetector {
            let str = out.string
            let full = NSRange(location: 0, length: (str as NSString).length)
            for match in detector.matches(in: str, range: full) {
                guard let url = match.url, url.scheme == "http" || url.scheme == "https" else { continue }
                if out.attribute(.link, at: match.range.location, effectiveRange: nil) == nil {
                    out.addAttributes([
                        .link: url,
                        .foregroundColor: NSColor.linkColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue
                    ], range: match.range)
                }
            }
        }
        return out
    }

    private static let inlineParenMathRx = try? NSRegularExpression(pattern: #"\\\((.+?)\\\)"#)
    private static let inlineDollarMathRx = try? NSRegularExpression(pattern: #"(?<!\\)\$([^\s$][^$]{0,80}?)\$"#)

    private static func formatInlineMathTokens(_ raw: String) -> String {
        guard raw.contains("$") || raw.contains("\\(") else { return raw }
        var s = raw
        if let rx = inlineParenMathRx {
            let matches = rx.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).reversed()
            for m in matches {
                let inner = (s as NSString).substring(with: m.range(at: 1))
                s = (s as NSString).replacingCharacters(in: m.range, with: MathFormatter.pretty(inner))
            }
        }
        if let rx = inlineDollarMathRx {
            let matches = rx.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).reversed()
            for m in matches {
                let inner = (s as NSString).substring(with: m.range(at: 1))
                // Only convert if it actually contains math symbols/operators (never currency like "$50 to $100")
                let looksMath = inner.contains("\\") || inner.contains("^") || inner.contains("_")
                    || inner.contains("=") || inner.contains("+") || inner.contains("/")
                if looksMath {
                    s = (s as NSString).replacingCharacters(in: m.range, with: MathFormatter.pretty(inner))
                }
            }
        }
        return s
    }
}

final class SelectableNSTextView: NSTextView {
    var wrapsToBounds: Bool = true

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if wrapsToBounds, newSize.width > 10, let tc = textContainer {
            if abs(tc.containerSize.width - newSize.width) > 1.0 {
                tc.containerSize = NSSize(width: newSize.width, height: CGFloat.greatestFiniteMagnitude)
            }
        }
    }
}

struct SelectableRichTextView: NSViewRepresentable {
    let attributedText: NSAttributedString
    let signature: Int
    var wrapsLines: Bool = true
    var fitContentWidth: Bool = false
    var onOpenLink: ((URL) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpenLink: onOpenLink)
    }

    func makeNSView(context: Context) -> SelectableNSTextView {
        let tv = SelectableNSTextView()
        tv.wrapsToBounds = wrapsLines
        tv.clipsToBounds = true
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = !wrapsLines
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = wrapsLines
        tv.textContainer?.lineBreakMode = .byWordWrapping
        tv.textContainer?.containerSize = NSSize(
            width: wrapsLines ? 340 : CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        tv.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        tv.delegate = context.coordinator
        tv.textStorage?.setAttributedString(attributedText)
        context.coordinator.lastSignature = signature
        return tv
    }

    func updateNSView(_ tv: SelectableNSTextView, context: Context) {
        context.coordinator.onOpenLink = onOpenLink
        if context.coordinator.lastSignature != signature {
            let prevSelection = tv.selectedRange()
            tv.textStorage?.setAttributedString(attributedText)
            context.coordinator.lastSignature = signature
            context.coordinator.cachedMeasureWidth = -1
            context.coordinator.cachedSize = nil
            if prevSelection.length > 0 && NSMaxRange(prevSelection) <= (tv.textStorage?.length ?? 0) {
                tv.setSelectedRange(prevSelection)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SelectableNSTextView, context: Context) -> CGSize? {
        guard let tc = nsView.textContainer, let lm = nsView.layoutManager else { return nil }
        let proposedW = proposal.width ?? -1
        if let cached = context.coordinator.cachedSize,
           context.coordinator.cachedSignature == signature,
           abs(context.coordinator.cachedMeasureWidth - proposedW) < 0.5 {
            return cached
        }
        let computed: CGSize
        if wrapsLines {
            let maxW = max(60, proposal.width ?? 420)
            tc.containerSize = NSSize(width: maxW, height: CGFloat.greatestFiniteMagnitude)
            lm.ensureLayout(for: tc)
            let rect = lm.usedRect(for: tc)
            let finalW = fitContentWidth ? min(maxW, max(24, ceil(rect.width) + 4)) : maxW
            if abs(tc.containerSize.width - finalW) > 0.5 {
                tc.containerSize = NSSize(width: finalW, height: CGFloat.greatestFiniteMagnitude)
                lm.ensureLayout(for: tc)
            }
            let finalRect = lm.usedRect(for: tc)
            computed = CGSize(width: finalW, height: max(18, ceil(finalRect.height) + 2))
        } else {
            tc.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            lm.ensureLayout(for: tc)
            let rect = lm.usedRect(for: tc)
            let minW = proposal.width ?? 0
            computed = CGSize(width: max(minW, ceil(rect.width) + 4), height: max(18, ceil(rect.height) + 2))
        }
        context.coordinator.cachedSignature = signature
        context.coordinator.cachedMeasureWidth = proposedW
        context.coordinator.cachedSize = computed
        return computed
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var lastSignature: Int = 0
        var cachedSignature: Int = 0
        var cachedMeasureWidth: CGFloat = -1
        var cachedSize: CGSize? = nil
        var onOpenLink: ((URL) -> Void)?

        init(onOpenLink: ((URL) -> Void)?) {
            self.onOpenLink = onOpenLink
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url: URL?
            if let u = link as? URL { url = u }
            else if let s = link as? String { url = URL(string: s) }
            else { url = nil }
            guard let url else { return false }
            if let onOpenLink {
                onOpenLink(url)
            } else {
                NSWorkspace.shared.open(url)
            }
            return true
        }
    }
}

// MARK: - SwiftUI Rich Markdown Renderer

struct MarkdownView: View {
    let text: String
    var onOpenURL: ((URL) -> Void)? = nil
    var onOpenCodeInOutput: ((String, String?, String) -> Void)? = nil

    private var segments: [MarkdownSegment] {
        let blocks = MarkdownParser.parse(text)
        var out: [MarkdownSegment] = []
        var pendingProse: [MarkdownBlock] = []
        var segIdx = 0

        func flushProse() {
            guard !pendingProse.isEmpty else { return }
            out.append(.prose(id: segIdx, blocks: pendingProse))
            segIdx += 1
            pendingProse.removeAll()
        }

        for block in blocks {
            switch block {
            case .code(let lang, let filename, let code, _):
                flushProse()
                out.append(.code(id: segIdx, language: lang, filename: filename, code: code))
                segIdx += 1
            case .table(let headers, let rows, _):
                flushProse()
                out.append(.table(id: segIdx, headers: headers, rows: rows))
                segIdx += 1
            case .callout(let kind, let text, _):
                flushProse()
                out.append(.callout(id: segIdx, kind: kind, text: text))
                segIdx += 1
            case .math(let latex, _):
                flushProse()
                out.append(.math(id: segIdx, latex: latex))
                segIdx += 1
            case .checklist(let items, _):
                flushProse()
                out.append(.checklist(id: segIdx, items: items))
                segIdx += 1
            case .details(let summary, let body, _):
                flushProse()
                out.append(.details(id: segIdx, summary: summary, body: body))
                segIdx += 1
            default:
                pendingProse.append(block)
            }
        }
        flushProse()
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(segments) { seg in
                switch seg {
                case .prose(_, let proseBlocks):
                    let attr = MarkdownAttributedBuilder.buildProse(from: proseBlocks)
                    SelectableRichTextView(
                        attributedText: attr,
                        signature: proseBlocks.hashValue,
                        wrapsLines: true,
                        onOpenLink: onOpenURL
                    )

                case .code(_, let lang, let filename, let code):
                    let lowerLang = lang.lowercased()
                    if lowerLang == "svg" || (lowerLang.isEmpty && code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<svg")) {
                        InlineSVGPreviewCard(svgCode: code, filename: filename)
                    } else if lowerLang == "mermaid" {
                        InlineMermaidDiagramCard(mermaidCode: code)
                    } else if lowerLang == "chart", let spec = InlineChartSpec.parse(code) {
                        InlineChartCard(rawJSON: code, spec: spec)
                    } else if lowerLang == "html" || lowerLang == "htm" {
                        InlineHTMLWidgetCard(htmlCode: code, filename: filename, onOpenInOutput: onOpenCodeInOutput)
                    } else {
                        CodeBlockCard(
                            language: lang,
                            filename: filename,
                            code: code,
                            onOpenInOutput: onOpenCodeInOutput
                        )
                    }

                case .callout(_, let kind, let text):
                    CalloutCard(kind: kind, text: text, onOpenURL: onOpenURL)

                case .math(_, let latex):
                    MathEquationCard(latex: latex)

                case .checklist(_, let items):
                    ChecklistBlockView(items: items, onOpenURL: onOpenURL)

                case .details(_, let summary, let body):
                    CollapsibleDetailsCard(summary: summary, bodyMarkdown: body, onOpenURL: onOpenURL, onOpenCodeInOutput: onOpenCodeInOutput)

                case .table(_, let headers, let rows):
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
                    .textSelection(.enabled)
                }
            }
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

    private var highlightedNS: NSAttributedString {
        let key = "\(language):\(code)"
        return MarkdownRenderCache.shared.highlightedCode(forKey: key) {
            let highlighted = NSMutableAttributedString(SyntaxHighlighter.highlight(code, language: language))
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 3
            let full = NSRange(location: 0, length: highlighted.length)
            highlighted.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular), range: full)
            highlighted.addAttribute(.paragraphStyle, value: para, range: full)
            return highlighted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(filename ?? (language.isEmpty ? "code" : language))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if filename != nil && !language.isEmpty {
                    Text(language)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(CodexTheme.subtleHover, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let onOpenInOutput {
                    Button {
                        onOpenInOutput(language, filename, code)
                    } label: {
                        Label("Inspect", systemImage: "sidebar.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Open in Right Output Pane")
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
                .foregroundStyle(copied ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(CodexTheme.cardBg)

            Divider().opacity(0.6)

            ScrollView(.horizontal, showsIndicators: true) {
                SelectableRichTextView(
                    attributedText: highlightedNS,
                    signature: code.hashValue ^ language.hashValue,
                    wrapsLines: false
                )
                .padding(12)
            }
        }
        .background(CodexTheme.inspectorBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
    }
}
