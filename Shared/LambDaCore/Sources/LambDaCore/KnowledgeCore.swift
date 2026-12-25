import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

// MARK: - 1. Local Offline BM25 Chunked Document Search (RAG for 100-Page PDFs, DOCX, CSV & Manuals)

public struct DocumentChunk: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var sourceName: String
    public var pageNumber: Int?
    public var chunkIndex: Int
    public var text: String

    public init(id: String = UUID().uuidString, sourceName: String, pageNumber: Int? = nil, chunkIndex: Int, text: String) {
        self.id = id
        self.sourceName = sourceName
        self.pageNumber = pageNumber
        self.chunkIndex = chunkIndex
        self.text = text
    }

    public var citationLabel: String {
        if let p = pageNumber { return "\(sourceName), p. \(p)" }
        return "\(sourceName), part \(chunkIndex + 1)"
    }
}

public struct IndexedDocument: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var sourcePath: String?
    public var pageCount: Int
    public var totalChars: Int
    public var chunks: [DocumentChunk]
    public var indexedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        sourcePath: String? = nil,
        pageCount: Int = 1,
        totalChars: Int,
        chunks: [DocumentChunk],
        indexedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.sourcePath = sourcePath
        self.pageCount = pageCount
        self.totalChars = totalChars
        self.chunks = chunks
        self.indexedAt = indexedAt
    }
}

public struct RAGHit: Sendable {
    public var chunk: DocumentChunk
    public var score: Double

    public init(chunk: DocumentChunk, score: Double) {
        self.chunk = chunk
        self.score = score
    }
}

public enum DocumentRAG {
    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "with", "this", "from", "are", "was", "were", "have", "has",
        "had", "not", "but", "you", "your", "about", "into", "what", "when", "where", "which",
        "who", "how", "can", "will", "would", "could", "should", "there", "their", "they", "them",
        "been", "being", "than", "then", "also", "just", "more", "some", "such", "only", "does"
    ]

    public static func tokenize(_ text: String) -> [String] {
        let lower = text.lowercased()
        var tokens: [String] = []
        var cur = ""
        for ch in lower {
            if ch.isLetter || ch.isNumber {
                cur.append(ch)
            } else if !cur.isEmpty {
                if cur.count >= 2 && !stopWords.contains(cur) {
                    tokens.append(cur)
                }
                cur = ""
            }
        }
        if cur.count >= 2 && !stopWords.contains(cur) {
            tokens.append(cur)
        }
        return tokens
    }

    public static func chunkPages(
        _ pages: [(page: Int?, text: String)],
        sourceName: String,
        chunkSize: Int = 950,
        overlap: Int = 150
    ) -> [DocumentChunk] {
        var out: [DocumentChunk] = []
        var idx = 0
        for entry in pages {
            let cleaned = entry.text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            if cleaned.count <= chunkSize {
                out.append(DocumentChunk(
                    id: "\(sourceName)#\(idx)",
                    sourceName: sourceName,
                    pageNumber: entry.page,
                    chunkIndex: idx,
                    text: cleaned
                ))
                idx += 1
                continue
            }

            let paragraphs = cleaned.components(separatedBy: "\n\n")
            var buf = ""
            for rawPara in paragraphs {
                let para = rawPara.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !para.isEmpty else { continue }
                if !buf.isEmpty && buf.count + para.count + 2 > chunkSize {
                    out.append(DocumentChunk(
                        id: "\(sourceName)#\(idx)",
                        sourceName: sourceName,
                        pageNumber: entry.page,
                        chunkIndex: idx,
                        text: buf
                    ))
                    idx += 1
                    let tail = String(buf.suffix(min(overlap, buf.count)))
                    buf = tail.isEmpty ? para : (tail + "\n" + para)
                } else {
                    buf = buf.isEmpty ? para : (buf + "\n\n" + para)
                }

                // Hard-split oversized single paragraphs cleanly
                while buf.count > chunkSize + 200 {
                    let cutIdx = buf.index(buf.startIndex, offsetBy: chunkSize)
                    let sliceEnd = buf[..<cutIdx].lastIndex(where: \.isWhitespace) ?? cutIdx
                    let piece = String(buf[..<sliceEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !piece.isEmpty {
                        out.append(DocumentChunk(
                            id: "\(sourceName)#\(idx)",
                            sourceName: sourceName,
                            pageNumber: entry.page,
                            chunkIndex: idx,
                            text: piece
                        ))
                        idx += 1
                    }
                    let remStart = buf.index(sliceEnd, offsetBy: -min(overlap, buf.distance(from: buf.startIndex, to: sliceEnd)), limitedBy: buf.startIndex) ?? sliceEnd
                    let nextBuf = String(buf[remStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if nextBuf.count >= buf.count { break }
                    buf = nextBuf
                }
            }
            if !buf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(DocumentChunk(
                    id: "\(sourceName)#\(idx)",
                    sourceName: sourceName,
                    pageNumber: entry.page,
                    chunkIndex: idx,
                    text: buf.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
                idx += 1
            }
        }
        return out
    }

    /// Chunks CSV/TSV spreadsheets while repeating the header row at the top of every chunk so column names are never lost.
    public static func chunkCSV(_ text: String, sourceName: String, rowsPerChunk: Int = 25) -> [DocumentChunk] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        guard !lines.isEmpty else { return [] }
        let header = lines[0]
        if lines.count <= rowsPerChunk + 1 {
            return [DocumentChunk(id: "\(sourceName)#0", sourceName: sourceName, pageNumber: 1, chunkIndex: 0, text: lines.joined(separator: "\n"))]
        }
        var chunks: [DocumentChunk] = []
        var rowStart = 1
        var cIdx = 0
        while rowStart < lines.count {
            let rowEnd = min(lines.count, rowStart + rowsPerChunk)
            let body = ([header] + lines[rowStart..<rowEnd]).joined(separator: "\n")
            chunks.append(DocumentChunk(
                id: "\(sourceName)#\(cIdx)",
                sourceName: sourceName,
                pageNumber: cIdx + 1,
                chunkIndex: cIdx,
                text: "Rows \(rowStart)-\(rowEnd - 1) of \(lines.count - 1):\n\(body)"
            ))
            cIdx += 1
            rowStart = rowEnd
        }
        return chunks
    }

    public static func indexPlainText(_ text: String, sourceName: String, sourcePath: String? = nil) -> IndexedDocument {
        let ext = (sourceName as NSString).pathExtension.lowercased()
        let chunks: [DocumentChunk]
        if ext == "csv" || ext == "tsv" {
            chunks = chunkCSV(text, sourceName: sourceName)
        } else {
            chunks = chunkPages([(page: nil, text: text)], sourceName: sourceName)
        }
        return IndexedDocument(
            name: sourceName,
            sourcePath: sourcePath,
            pageCount: max(1, chunks.compactMap(\.pageNumber).max() ?? 1),
            totalChars: text.count,
            chunks: chunks
        )
    }

    /// Hybrid Semantic (Apple NaturalLanguage sentence embeddings) + BM25 Lexical Search via Reciprocal Rank Fusion (100% offline, zero downloads!).
    public static func search(
        query: String,
        in documents: [IndexedDocument],
        topK: Int = 6,
        maxTotalChars: Int = 7500
    ) -> [RAGHit] {
        let allChunks = documents.flatMap(\.chunks)
        guard !allChunks.isEmpty else { return [] }
        let qTokens = tokenize(query)
        let qLower = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        // If the query has no meaningful content words (e.g. "summarize this"), return leading & distributed chunks
        if qTokens.isEmpty {
            let strideStep = max(1, allChunks.count / max(1, topK))
            var picks: [RAGHit] = []
            var usedChars = 0
            var i = 0
            while i < allChunks.count && picks.count < topK {
                let c = allChunks[i]
                if usedChars + c.text.count > maxTotalChars && !picks.isEmpty { break }
                picks.append(RAGHit(chunk: c, score: 1.0))
                usedChars += c.text.count
                i += strideStep
            }
            return picks
        }

        let n = Double(allChunks.count)
        let docTokenLists = allChunks.map { tokenize($0.text + " " + $0.sourceName) }
        let avgLen = max(1.0, Double(docTokenLists.reduce(0) { $0 + $1.count }) / n)

        var df: [String: Int] = [:]
        let uniqueQueryTerms = Set(qTokens)
        for tokens in docTokenLists {
            let set = Set(tokens)
            for term in uniqueQueryTerms where set.contains(term) {
                df[term, default: 0] += 1
            }
        }

        // 1. Lexical BM25 + exact phrase score
        let k1 = 1.5
        let b = 0.75
        var bm25Scores: [Double] = Array(repeating: 0.0, count: allChunks.count)
        for (i, chunk) in allChunks.enumerated() {
            let tokens = docTokenLists[i]
            let dl = Double(tokens.count)
            var tf: [String: Int] = [:]
            for t in tokens where uniqueQueryTerms.contains(t) {
                tf[t, default: 0] += 1
            }
            var score = 0.0
            for term in uniqueQueryTerms {
                guard let f = tf[term], f > 0 else { continue }
                let docFreq = Double(df[term] ?? 0)
                let idf = log(((n - docFreq + 0.5) / (docFreq + 0.5)) + 1.0)
                let num = Double(f) * (k1 + 1.0)
                let den = Double(f) + k1 * (1.0 - b + b * (dl / avgLen))
                score += idf * (num / max(0.001, den))
            }
            if qLower.count >= 4 && chunk.text.lowercased().contains(qLower) {
                score += 4.5
            }
            bm25Scores[i] = score
        }

        // 2. Semantic score via built-in Apple NaturalLanguage word + sentence embeddings (zero downloads, 100% offline!)
        let semanticScores = computeSemanticScores(query: query, queryTokens: Array(uniqueQueryTerms), chunks: allChunks, docTokenLists: docTokenLists)

        // 3. Reciprocal Rank Fusion (RRF) combining exact BM25 and conceptual semantic similarity
        let bm25Ranked = bm25Scores.enumerated().filter { $0.element > 0 }.sorted { $0.element > $1.element }.map(\.offset)
        let maxSem = semanticScores.max() ?? 0
        let semCutoff = max(0.15, maxSem * 0.55)
        let semRanked = semanticScores.enumerated().filter { $0.element >= semCutoff }.sorted { $0.element > $1.element }.map(\.offset)

        var rrfByIndex: [Int: Double] = [:]
        for (rank, idx) in bm25Ranked.enumerated() {
            // Give lexical exact/BM25 strong weight so exact IDs & numbers always stay #1
            rrfByIndex[idx, default: 0] += 1.35 / Double(40 + rank + 1)
            if bm25Scores[idx] >= 4.0 { rrfByIndex[idx, default: 0] += 0.04 }
        }
        for (rank, idx) in semRanked.enumerated() {
            rrfByIndex[idx, default: 0] += 1.0 / Double(45 + rank + 1)
        }

        if rrfByIndex.isEmpty {
            return Array(allChunks.prefix(min(topK, 3))).map { RAGHit(chunk: $0, score: 0.1) }
        }

        let sortedIndices = rrfByIndex.sorted { $0.value > $1.value }.map(\.key)
        var out: [RAGHit] = []
        var chars = 0
        for idx in sortedIndices {
            if out.count >= topK { break }
            let chunk = allChunks[idx]
            if chars + chunk.text.count > maxTotalChars && !out.isEmpty { continue }
            out.append(RAGHit(chunk: chunk, score: rrfByIndex[idx] ?? 0))
            chars += chunk.text.count
        }
        return out
    }

    private static func computeSemanticScores(
        query: String,
        queryTokens: [String],
        chunks: [DocumentChunk],
        docTokenLists: [[String]]
    ) -> [Double] {
        var scores = Array(repeating: 0.0, count: chunks.count)
        guard chunks.count <= 400 else { return scores }

        #if canImport(NaturalLanguage)
        // Word-level MaxSim via Apple's built-in NLEmbedding catches concept pairs like dog <-> canine, car <-> vehicle, cost <-> deductible
        if let wordEmb = NLEmbedding.wordEmbedding(for: .english), !queryTokens.isEmpty {
            let qVecs = queryTokens.compactMap { wordEmb.vector(for: $0) }
            if !qVecs.isEmpty {
                for (i, tokens) in docTokenLists.enumerated() {
                    let uniqueDocWords = Array(Set(tokens).prefix(70))
                    let dVecs = uniqueDocWords.compactMap { wordEmb.vector(for: $0) }
                    guard !dVecs.isEmpty else { continue }
                    var bestSum = 0.0
                    for qv in qVecs {
                        var best = 0.0
                        for dv in dVecs {
                            let sim = cosineSimilarity(qv, dv)
                            if sim > best { best = sim }
                        }
                        bestSum += max(0, best)
                    }
                    scores[i] += (bestSum / Double(qVecs.count)) * 0.70
                }
            }
        }
        // Blend sentence-level embedding when available on macOS/iOS
        if let sentEmb = NLEmbedding.sentenceEmbedding(for: .english),
           let qVec = sentEmb.vector(for: String(query.prefix(260))) {
            for (i, chunk) in chunks.enumerated() {
                if let cVec = sentEmb.vector(for: String(chunk.text.prefix(420))) {
                    scores[i] += max(0, cosineSimilarity(qVec, cVec)) * 0.30
                }
            }
        }
        #endif
        return scores
    }

    private static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        let denom = sqrt(na) * sqrt(nb)
        return denom > 0 ? (dot / denom) : 0
    }

    public static func formatContextBlock(hits: [RAGHit]) -> String {
        guard !hits.isEmpty else { return "" }
        var lines = ["[Relevant excerpts retrieved locally from attached/Space documents — cite sources inline like [Filename, p. N]:]"]
        for (idx, hit) in hits.enumerated() {
            lines.append("\n--- Excerpt \(idx + 1) [\(hit.chunk.citationLabel)] ---\n\(hit.chunk.text)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 2. Editable Local Memory, Spaces & Saved Routines

public enum MemoryCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case preference = "Preference"
    case family = "Family"
    case work = "Work & Code"
    case general = "General"

    public var id: String { rawValue }
    public var icon: String {
        switch self {
        case .preference: return "slider.horizontal.3"
        case .family: return "house.fill"
        case .work: return "hammer.fill"
        case .general: return "bookmark.fill"
        }
    }
}

public struct MemoryItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    public var category: MemoryCategory
    public var isEnabled: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        text: String,
        category: MemoryCategory = .general,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.category = category
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct SpaceCollection: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var instructions: String
    public var documents: [IndexedDocument]
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "folder.fill",
        instructions: String = "",
        documents: [IndexedDocument] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.instructions = instructions
        self.documents = documents
        self.updatedAt = updatedAt
    }
}

public struct SavedRoutine: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var icon: String
    public var prompt: String
    public var prefersWeb: Bool
    public var prefersEveryday: Bool
    public var isScheduled: Bool
    public var scheduleHour: Int
    public var scheduleMinute: Int
    public var lastRunDayKey: String?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        icon: String = "bolt.fill",
        prompt: String,
        prefersWeb: Bool = true,
        prefersEveryday: Bool = true,
        isScheduled: Bool = false,
        scheduleHour: Int = 8,
        scheduleMinute: Int = 0,
        lastRunDayKey: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.prompt = prompt
        self.prefersWeb = prefersWeb
        self.prefersEveryday = prefersEveryday
        self.isScheduled = isScheduled
        self.scheduleHour = scheduleHour
        self.scheduleMinute = scheduleMinute
        self.lastRunDayKey = lastRunDayKey
        self.updatedAt = updatedAt
    }

    public static let starterRoutines: [SavedRoutine] = [
        SavedRoutine(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            title: "Morning Tech & World Briefing",
            icon: "sun.horizon.fill",
            prompt: "Search the web for today's top 5 most interesting technology and world headlines. Summarize them cleanly with a quick checklist of anything worth following up on and cite your sources.",
            prefersWeb: true,
            prefersEveryday: true
        ),
        SavedRoutine(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            title: "Review Git Diff & Run Tests",
            icon: "checkmark.shield.fill",
            prompt: "Inspect the current workspace `git diff`, flag any bugs or edge cases, and run the project's test suite to verify everything passes.",
            prefersWeb: false,
            prefersEveryday: false
        ),
        SavedRoutine(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            title: "Check Recent Amazon Orders",
            icon: "shippingbox.fill",
            prompt: "Open https://www.amazon.com/gp/css/order-history in the built-in Browser pane and help me review my most recent orders.",
            prefersWeb: true,
            prefersEveryday: true
        ),
        SavedRoutine(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
            title: "Easy Weeknight Dinner Plan",
            icon: "fork.knife",
            prompt: "Create a 5-day easy weeknight dinner plan with a clean Markdown table and an interactive shopping checklist.",
            prefersWeb: false,
            prefersEveryday: true
        )
    ]
}

// MARK: - 3. Smart Auto Model Router

public struct RoutingCandidate: Sendable {
    public var id: String
    public var displayName: String
    public var isLocal: Bool
    public var isFast: Bool
    public var isCoding: Bool
    public var supportsVision: Bool
    public var supportsTools: Bool
    public var contextLength: Int
    public var measuredTPS: Double?

    public init(
        id: String,
        displayName: String,
        isLocal: Bool,
        isFast: Bool,
        isCoding: Bool,
        supportsVision: Bool,
        supportsTools: Bool,
        contextLength: Int,
        measuredTPS: Double? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.isLocal = isLocal
        self.isFast = isFast
        self.isCoding = isCoding
        self.supportsVision = supportsVision
        self.supportsTools = supportsTools
        self.contextLength = contextLength
        self.measuredTPS = measuredTPS
    }
}

public enum SmartModelRouter {
    public static let autoModelID = "auto:smart"

    private static func speedSuffix(_ tps: Double?) -> String {
        guard let tps, tps > 0 else { return "" }
        return String(format: " · %.0f tok/s", tps)
    }

    private static func fastestFirst(_ list: [RoutingCandidate]) -> [RoutingCandidate] {
        list.enumerated().sorted { lhs, rhs in
            let lSpeed = lhs.element.measuredTPS ?? -1
            let rSpeed = rhs.element.measuredTPS ?? -1
            if abs(lSpeed - rSpeed) > 0.5 { return lSpeed > rSpeed }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    public static func chooseModel(
        prompt: String,
        hasImages: Bool,
        hasWorkspace: Bool,
        estimatedPromptTokens: Int,
        prefersCodeMode: Bool,
        allowCloudFallback: Bool,
        candidates: [RoutingCandidate]
    ) -> (modelID: String, reason: String)? {
        guard !candidates.isEmpty else { return nil }
        let local = candidates.filter(\.isLocal)
        let cloud = candidates.filter { !$0.isLocal }
        let lower = prompt.lowercased()

        // 1. Vision required -> pick fastest local vision model first, else cloud vision
        if hasImages {
            if let lv = fastestFirst(local.filter(\.supportsVision)).first {
                return (lv.id, "Auto → \(lv.displayName) (local vision\(speedSuffix(lv.measuredTPS)))")
            }
            if allowCloudFallback, let cv = cloud.first(where: \.supportsVision) {
                return (cv.id, "Auto → \(cv.displayName) (cloud vision)")
            }
        }

        // 2. Massive context (> 24K tokens) -> cloud 128K+ if allowed, else largest-context local
        if estimatedPromptTokens > 24_000 {
            if allowCloudFallback, let bigCloud = cloud.max(by: { $0.contextLength < $1.contextLength }), bigCloud.contextLength >= 64_000 {
                return (bigCloud.id, "Auto → \(bigCloud.displayName) (long document)")
            }
            if let bigLocal = local.max(by: { $0.contextLength < $1.contextLength }) {
                return (bigLocal.id, "Auto → \(bigLocal.displayName) (largest local context)")
            }
        }

        // 3. Coding / workspace agent -> prefer local coding+tools model (tie-break by measured tok/s!)
        let looksCoding = hasWorkspace || prefersCodeMode
            || lower.contains("swift") || lower.contains("python") || lower.contains("refactor")
            || lower.contains("debug") || lower.contains("unit test") || lower.contains("git diff")
        if looksCoding {
            if let coder = fastestFirst(local.filter { $0.isCoding && $0.supportsTools }).first
                ?? fastestFirst(local.filter { $0.supportsTools && !$0.isFast }).first
                ?? fastestFirst(local.filter(\.supportsTools)).first {
                return (coder.id, "Auto → \(coder.displayName) (coding\(speedSuffix(coder.measuredTPS)))")
            }
        }

        // 4. Quick short factual/casual prompt without tools/URLs -> fastest measured local model or compact fast model
        let isSimpleShort = prompt.count < 90 && !lower.contains("http") && !lower.contains("draw")
            && !lower.contains("chart") && !lower.contains("diagram") && !lower.contains("mermaid")
            && !hasWorkspace
        if isSimpleShort {
            let measuredFast = fastestFirst(local.filter { ($0.measuredTPS ?? 0) >= 35.0 })
            if let fastMeasured = measuredFast.first {
                return (fastMeasured.id, "Auto → \(fastMeasured.displayName) (fast local\(speedSuffix(fastMeasured.measuredTPS)))")
            }
            if let fastLocal = fastestFirst(local.filter(\.isFast)).first {
                return (fastLocal.id, "Auto → \(fastLocal.displayName) (fast local\(speedSuffix(fastLocal.measuredTPS)))")
            }
        }

        // 5. Balanced default -> strongest local tool-capable model (tie-break by measured tok/s), then any local, then cloud
        if let strongLocal = fastestFirst(local.filter { $0.supportsTools && !$0.isFast }).first ?? fastestFirst(local).first {
            return (strongLocal.id, "Auto → \(strongLocal.displayName) (private local\(speedSuffix(strongLocal.measuredTPS)))")
        }
        if let firstCloud = cloud.first {
            return (firstCloud.id, "Auto → \(firstCloud.displayName)")
        }
        return nil
    }
}

// MARK: - 4. Unified Diff Hunk Parser (For Hunk-by-Hunk Review & Selective Apply/Revert)

public struct ParsedDiffHunk: Identifiable, Hashable, Sendable {
    public var id: Int
    public var header: String
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    public var lines: [String]
    public var addedCount: Int
    public var removedCount: Int

    public init(id: Int, header: String, oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, lines: [String]) {
        self.id = id
        self.header = header
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.lines = lines
        self.addedCount = lines.filter { $0.hasPrefix("+") }.count
        self.removedCount = lines.filter { $0.hasPrefix("-") }.count
    }
}

public struct ParsedUnifiedDiff: Sendable {
    public var fileHeaders: [String]
    public var hunks: [ParsedDiffHunk]

    public func patchForSingleHunk(_ hunk: ParsedDiffHunk) -> String {
        var out = fileHeaders
        out.append(hunk.header)
        out.append(contentsOf: hunk.lines)
        return out.joined(separator: "\n") + "\n"
    }
}

public enum DiffHunkParser {
    public static func parse(_ rawDiff: String) -> ParsedUnifiedDiff {
        let lines = rawDiff.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var headers: [String] = []
        var hunks: [ParsedDiffHunk] = []
        var currentHeader: String? = nil
        var currentLines: [String] = []
        var hunkMeta: (Int, Int, Int, Int) = (1, 0, 1, 0)

        let hunkRx = try? NSRegularExpression(pattern: #"^@@\s+-(\d+)(?:,(\d+))?\s+\+(\d+)(?:,(\d+))?\s+@@"#)

        func flushHunk() {
            guard let hdr = currentHeader else { return }
            // Drop trailing empty line introduced by final trailing newline
            var trimmed = currentLines
            while let last = trimmed.last, last.isEmpty { trimmed.removeLast() }
            hunks.append(ParsedDiffHunk(
                id: hunks.count,
                header: hdr,
                oldStart: hunkMeta.0,
                oldCount: hunkMeta.1,
                newStart: hunkMeta.2,
                newCount: hunkMeta.3,
                lines: trimmed
            ))
            currentHeader = nil
            currentLines = []
        }

        for line in lines {
            if line.hasPrefix("@@ ") {
                flushHunk()
                currentHeader = line
                if let hunkRx, let m = hunkRx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let ns = line as NSString
                    let os = Int(ns.substring(with: m.range(at: 1))) ?? 1
                    let oc = m.range(at: 2).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 2))) ?? 1) : 1
                    let nsStart = Int(ns.substring(with: m.range(at: 3))) ?? 1
                    let nc = m.range(at: 4).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 4))) ?? 1) : 1
                    hunkMeta = (os, oc, nsStart, nc)
                }
            } else if currentHeader == nil {
                if !line.isEmpty { headers.append(line) }
            } else {
                currentLines.append(line)
            }
        }
        flushHunk()
        return ParsedUnifiedDiff(fileHeaders: headers, hunks: hunks)
    }
}

// MARK: - 5. Cross-Platform Conflict-Free Sync Envelope & LWW Merger (Mac ↔ iPhone)

public struct SyncedMessageRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var role: String
    public var content: String
    public var thinking: String?
    public var modelName: String?
    public var createdAt: Date

    public init(id: UUID, role: String, content: String, thinking: String? = nil, modelName: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.content = content
        self.thinking = thinking
        self.modelName = modelName
        self.createdAt = createdAt
    }
}

public struct SyncedChatRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var customTitle: String?
    public var isPinned: Bool
    public var updatedAt: Date
    public var messages: [SyncedMessageRecord]

    public init(id: UUID, customTitle: String? = nil, isPinned: Bool = false, updatedAt: Date = Date(), messages: [SyncedMessageRecord]) {
        self.id = id
        self.customTitle = customTitle
        self.isPinned = isPinned
        self.updatedAt = updatedAt
        self.messages = messages
    }
}

public struct LambDaSyncBundle: Codable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var deviceName: String
    public var chats: [SyncedChatRecord]
    public var memories: [MemoryItem]
    public var routines: [SavedRoutine]

    public init(
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        deviceName: String,
        chats: [SyncedChatRecord],
        memories: [MemoryItem] = [],
        routines: [SavedRoutine] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.deviceName = deviceName
        self.chats = chats
        self.memories = memories
        self.routines = routines
    }
}

public enum SyncMergeEngine {
    /// Last-writer-wins merge by UUID + updatedAt (preserving unique messages when message count grows).
    public static func mergeChats(local: [SyncedChatRecord], remote: [SyncedChatRecord]) -> [SyncedChatRecord] {
        var map: [UUID: SyncedChatRecord] = [:]
        for c in local { map[c.id] = c }
        for r in remote {
            if let existing = map[r.id] {
                if r.updatedAt > existing.updatedAt || (r.updatedAt == existing.updatedAt && r.messages.count > existing.messages.count) {
                    map[r.id] = r
                }
            } else {
                map[r.id] = r
            }
        }
        return map.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func mergeMemories(local: [MemoryItem], remote: [MemoryItem]) -> [MemoryItem] {
        var map: [UUID: MemoryItem] = [:]
        for m in local { map[m.id] = m }
        for r in remote {
            if let existing = map[r.id] {
                if r.updatedAt > existing.updatedAt { map[r.id] = r }
            } else if !map.values.contains(where: { $0.text.lowercased() == r.text.lowercased() }) {
                map[r.id] = r
            }
        }
        return map.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func mergeRoutines(local: [SavedRoutine], remote: [SavedRoutine]) -> [SavedRoutine] {
        var map: [UUID: SavedRoutine] = [:]
        for item in local { map[item.id] = item }
        for r in remote {
            if let existing = map[r.id] {
                if r.updatedAt > existing.updatedAt { map[r.id] = r }
            } else {
                map[r.id] = r
            }
        }
        return map.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

// MARK: - 6. Real Model Speed Benchmarks, Parallel Sub-Agents & Cross-Platform Deep Links (LambDa 7.0)

public struct ModelBenchmarkRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: String { modelID }
    public var modelID: String
    public var ttftMs: Int
    public var tokensPerSecond: Double
    public var outputTokens: Int
    public var measuredAt: Date

    public init(
        modelID: String,
        ttftMs: Int,
        tokensPerSecond: Double,
        outputTokens: Int,
        measuredAt: Date = Date()
    ) {
        self.modelID = modelID
        self.ttftMs = max(1, ttftMs)
        self.tokensPerSecond = max(0, tokensPerSecond)
        self.outputTokens = max(0, outputTokens)
        self.measuredAt = measuredAt
    }

    public var compactBadge: String {
        String(format: "%.0f tok/s", tokensPerSecond)
    }

    public var detailedBadge: String {
        String(format: "%.1f tok/s · %dms TTFT", tokensPerSecond, ttftMs)
    }
}

public enum SubAgentStatus: String, Codable, Sendable {
    case pending
    case running
    case completed
    case failed
}

public struct SubAgentRunRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var role: String
    public var prompt: String
    public var status: SubAgentStatus
    public var output: String
    public var modelName: String?
    public var durationSeconds: Double?
    public var usedWeb: Bool

    public init(
        id: String = UUID().uuidString,
        role: String,
        prompt: String,
        status: SubAgentStatus = .pending,
        output: String = "",
        modelName: String? = nil,
        durationSeconds: Double? = nil,
        usedWeb: Bool = false
    ) {
        self.id = id
        self.role = role
        self.prompt = prompt
        self.status = status
        self.output = output
        self.modelName = modelName
        self.durationSeconds = durationSeconds
        self.usedWeb = usedWeb
    }
}

public struct LambDaDeepLinkPayload: Equatable, Sendable {
    public var prompt: String
    public var autoSend: Bool
    public var sharedURL: String?
    public var filePath: String?

    public init(prompt: String, autoSend: Bool = false, sharedURL: String? = nil, filePath: String? = nil) {
        self.prompt = prompt
        self.autoSend = autoSend
        self.sharedURL = sharedURL
        self.filePath = filePath
    }
}

public enum LambDaDeepLinkParser {
    /// Parses `lambda://ask?q=...&auto=1` and `lambda://share?text=...&url=...&title=...&file=...` cleanly across macOS and iOS.
    public static func parse(_ url: URL) -> LambDaDeepLinkPayload? {
        guard url.scheme?.lowercased() == "lambda" else { return nil }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = comps.queryItems ?? []
        func val(_ keys: String...) -> String? {
            for k in keys {
                if let raw = items.first(where: { $0.name.lowercased() == k })?.value {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            return nil
        }

        let host = (comps.host ?? "").lowercased()
        let autoFlag = val("auto", "send")?.lowercased()
        let autoSend: Bool = {
            if let autoFlag { return autoFlag == "1" || autoFlag == "true" || autoFlag == "yes" }
            return host == "ask"
        }()

        let filePath = val("file", "path")
        let sharedURL = val("url", "link")
        let title = val("title")

        if let q = val("q", "prompt", "text") {
            var body = q
            if let sharedURL, !body.contains(sharedURL) {
                body += "\n\(sharedURL)"
            }
            return LambDaDeepLinkPayload(prompt: body, autoSend: autoSend, sharedURL: sharedURL, filePath: filePath)
        }

        if let sharedURL {
            let prefix = title.map { "Summarize or help with \"\($0)\": " } ?? "Summarize or help with this link: "
            return LambDaDeepLinkPayload(prompt: prefix + sharedURL, autoSend: autoSend, sharedURL: sharedURL, filePath: filePath)
        }

        if let filePath {
            let name = URL(fileURLWithPath: filePath).lastPathComponent
            return LambDaDeepLinkPayload(prompt: "Help me analyze \(name).", autoSend: false, sharedURL: nil, filePath: filePath)
        }

        return nil
    }

    /// Builds a clean `lambda://share?...` handoff URL (used by iOS Share Extension & macOS integrations).
    public static func buildShareURL(text: String? = nil, urlString: String? = nil, title: String? = nil, autoSend: Bool = false) -> URL? {
        var comps = URLComponents()
        comps.scheme = "lambda"
        comps.host = "share"
        var qItems: [URLQueryItem] = []
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            qItems.append(URLQueryItem(name: "text", value: String(text.prefix(4000))))
        }
        if let urlString, !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            qItems.append(URLQueryItem(name: "url", value: String(urlString.prefix(1200))))
        }
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            qItems.append(URLQueryItem(name: "title", value: String(title.prefix(240))))
        }
        if autoSend {
            qItems.append(URLQueryItem(name: "auto", value: "1"))
        }
        guard !qItems.isEmpty else { return nil }
        comps.queryItems = qItems
        return comps.url
    }
}
