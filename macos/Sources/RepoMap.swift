import Foundation

// MARK: - Lightweight Multi-Language Symbol Indexer & Compact Repo Map

struct CodeSymbol: Identifiable, Hashable, Sendable {
    var id: String { "\(file):\(line):\(name)" }
    var file: String
    var line: Int
    var kind: String
    var name: String
    var signature: String
}

struct RepoMapSnapshot: Sendable {
    var symbols: [CodeSymbol]
    var compactSummary: String
    var fileCount: Int
}

enum RepoMap {
    private struct PatternSpec {
        let extensions: Set<String>
        let kind: String
        let regex: String
    }

    private static let patterns: [PatternSpec] = [
        // Swift
        PatternSpec(extensions: ["swift"], kind: "type", regex: #"^\s*(?:public|private|internal|fileprivate|final|open|indirect)?\s*(?:struct|class|enum|protocol|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"#),
        PatternSpec(extensions: ["swift"], kind: "func", regex: #"^\s*(?:public|private|internal|fileprivate|static|class|mutating|override|nonisolated|@MainActor)?\s*func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#),
        // Python
        PatternSpec(extensions: ["py"], kind: "class", regex: #"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)"#),
        PatternSpec(extensions: ["py"], kind: "func", regex: #"^\s*(?:async\s+)?def\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#),
        // JavaScript / TypeScript
        PatternSpec(extensions: ["js", "mjs", "cjs", "ts", "tsx", "jsx"], kind: "type", regex: #"^\s*(?:export\s+)?(?:default\s+)?(?:class|interface|type|enum)\s+([A-Za-z_][A-Za-z0-9_]*)"#),
        PatternSpec(extensions: ["js", "mjs", "cjs", "ts", "tsx", "jsx"], kind: "func", regex: #"^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?function\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#),
        // Rust
        PatternSpec(extensions: ["rs"], kind: "type", regex: #"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:struct|enum|trait|impl)\s+([A-Za-z_][A-Za-z0-9_]*)"#),
        PatternSpec(extensions: ["rs"], kind: "func", regex: #"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?fn\s+([A-Za-z_][A-Za-z0-9_]*)"#),
        // Go
        PatternSpec(extensions: ["go"], kind: "type", regex: #"^\s*type\s+([A-Za-z_][A-Za-z0-9_]*)\s+(?:struct|interface)"#),
        PatternSpec(extensions: ["go"], kind: "func", regex: #"^\s*func\s+(?:\([^)]*\)\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\("#),
        // C / C++ / Java / Kotlin
        PatternSpec(extensions: ["c", "h", "cc", "cpp", "hpp", "java", "kt"], kind: "type", regex: #"^\s*(?:public|private|protected|data|sealed|abstract)?\s*(?:class|struct|interface|enum)\s+([A-Za-z_][A-Za-z0-9_]*)"#),
        PatternSpec(extensions: ["kt"], kind: "func", regex: #"^\s*(?:public|private|internal|override|suspend)?\s*fun\s+([A-Za-z_][A-Za-z0-9_]*)"#),
    ]

    static func build(in root: URL, maxFiles: Int = 220, maxPromptChars: Int = 3600) -> RepoMapSnapshot {
        let files = WorkspaceTools.listAllFiles(in: root, limit: maxFiles)
        var allSymbols: [CodeSymbol] = []
        var grouped: [(file: String, syms: [CodeSymbol])] = []

        // Compile regexes once
        let compiled: [(extensions: Set<String>, kind: String, regex: NSRegularExpression)] = patterns.compactMap { p in
            guard let r = try? NSRegularExpression(pattern: p.regex) else { return nil }
            return (p.extensions, p.kind, r)
        }

        for entry in files {
            let ext = URL(fileURLWithPath: entry.relativePath).pathExtension.lowercased()
            let matching = compiled.filter { $0.extensions.contains(ext) }
            guard !matching.isEmpty, entry.sizeBytes <= 400_000 else { continue }
            guard let url = try? WorkspaceTools.resolveSafePath(entry.relativePath, root: root),
                  let data = try? Data(contentsOf: url),
                  !data.prefix(1024).contains(0),
                  let text = String(data: data, encoding: .utf8) else { continue }

            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var fileSyms: [CodeSymbol] = []
            for (idx, rawLine) in lines.enumerated() {
                let line = String(rawLine)
                let nsRange = NSRange(line.startIndex..., in: line)
                for spec in matching {
                    if let m = spec.regex.firstMatch(in: line, range: nsRange),
                       m.numberOfRanges >= 2,
                       let r = Range(m.range(at: 1), in: line) {
                        let name = String(line[r])
                        let sig = String(line.trimmingCharacters(in: .whitespaces).prefix(110))
                        fileSyms.append(CodeSymbol(file: entry.relativePath, line: idx + 1, kind: spec.kind, name: name, signature: sig))
                        break
                    }
                }
            }
            if !fileSyms.isEmpty {
                allSymbols.append(contentsOf: fileSyms)
                grouped.append((entry.relativePath, fileSyms))
            }
        }

        // Build compact prompt-ready Repo Map capped cleanly to maxPromptChars
        var outLines: [String] = []
        var totalChars = 0
        for (file, syms) in grouped {
            let names = syms.prefix(14).map { "\($0.name):\($0.line)" }.joined(separator: ", ")
            let suffix = syms.count > 14 ? " (+\(syms.count - 14))" : ""
            let row = "\(file): \(names)\(suffix)"
            if totalChars + row.count + 1 > maxPromptChars {
                outLines.append("... (\(grouped.count - outLines.count) more indexed files; use find_symbol to search all \(allSymbols.count) symbols)")
                break
            }
            outLines.append(row)
            totalChars += row.count + 1
        }

        return RepoMapSnapshot(
            symbols: allSymbols,
            compactSummary: outLines.joined(separator: "\n"),
            fileCount: files.count
        )
    }

    static func search(query: String, in snapshot: RepoMapSnapshot) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return "Error: Empty symbol query." }
        let matches = snapshot.symbols.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.signature.localizedCaseInsensitiveContains(q)
        }
        if matches.isEmpty {
            return "No symbols matching '\(q)' across \(snapshot.symbols.count) indexed symbols."
        }
        let lines = matches.prefix(50).map { "\($0.file):\($0.line) [\($0.kind)] \($0.signature)" }
        var out = lines.joined(separator: "\n")
        if matches.count > 50 {
            out += "\n... (\(matches.count - 50) more matches)"
        }
        return out
    }
}
