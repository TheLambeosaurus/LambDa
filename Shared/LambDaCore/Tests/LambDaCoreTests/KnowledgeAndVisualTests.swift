import XCTest
@testable import LambDaCore

final class KnowledgeAndVisualTests: XCTestCase {
    func testDocumentRAGBM25FindsExactPageInLargeDocument() {
        var pages: [(page: Int?, text: String)] = []
        for p in 1...40 {
            if p == 27 {
                pages.append((p, "Section 9.4 Comprehensive Collision Coverage. Your annual collision deductible is $500 per incident, and glass repair has a $0 deductible when handled by an approved shop."))
            } else {
                pages.append((p, "Page \(p) standard general policy boilerplate conditions and administrative definitions for policyholders."))
            }
        }
        let chunks = DocumentRAG.chunkPages(pages, sourceName: "AutoPolicy.pdf")
        let doc = IndexedDocument(name: "AutoPolicy.pdf", pageCount: 40, totalChars: chunks.reduce(0) { $0 + $1.text.count }, chunks: chunks)

        let hits = DocumentRAG.search(query: "What is my collision deductible?", in: [doc], topK: 3)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits[0].chunk.pageNumber, 27)
        XCTAssertTrue(hits[0].chunk.text.contains("$500"))
        XCTAssertEqual(hits[0].chunk.citationLabel, "AutoPolicy.pdf, p. 27")
    }

    func testDocumentRAGHybridSemanticFindsConceptualMatchWithZeroWordOverlap() {
        let pages: [(page: Int?, text: String)] = [
            (1, "Monthly utility payment schedule, water billing, and trash collection guidelines."),
            (2, "Parking permits, garage gate transmitters, and guest vehicle registration rules."),
            (3, "Domestic canine companions and feline animals are warmly welcomed on the premises with a small refundable deposit."),
            (4, "Kitchen appliance maintenance, refrigerator filters, and dishwasher warranty contacts.")
        ]
        let doc = IndexedDocument(name: "Lease.pdf", pageCount: 4, totalChars: 420, chunks: DocumentRAG.chunkPages(pages, sourceName: "Lease.pdf"))
        // Zero exact shared keywords ("dog" vs "canine companions") — tests Apple NaturalLanguage semantic embedding fusion!
        let hits = DocumentRAG.search(query: "Can I bring my pet dog?", in: [doc], topK: 2)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits[0].chunk.pageNumber, 3)
    }

    func testDocumentRAGChunkCSVPreservesHeadersInEveryChunk() {
        var rows = ["Date,Category,Amount,Merchant"]
        for i in 1...60 {
            rows.append("2026-12-\(String(format: "%02d", (i % 28) + 1)),Groceries,\(i * 5).00,TraderJoes\(i)")
        }
        let doc = DocumentRAG.indexPlainText(rows.joined(separator: "\n"), sourceName: "Budget.csv")
        XCTAssertGreaterThanOrEqual(doc.chunks.count, 3)
        for chunk in doc.chunks {
            XCTAssertTrue(chunk.text.contains("Date,Category,Amount,Merchant"))
        }
        let hits = DocumentRAG.search(query: "TraderJoes52", in: [doc], topK: 2)
        XCTAssertTrue(hits.first?.chunk.text.contains("TraderJoes52") == true)
    }

    func testSmartModelRouterRoutesByTaskAndCapabilities() {
        let candidates = [
            RoutingCandidate(id: "qwen3:4b", displayName: "Qwen 3 4B", isLocal: true, isFast: true, isCoding: false, supportsVision: false, supportsTools: true, contextLength: 32768),
            RoutingCandidate(id: "gemma4:12b", displayName: "Gemma 4 12B", isLocal: true, isFast: false, isCoding: false, supportsVision: true, supportsTools: true, contextLength: 16384),
            RoutingCandidate(id: "qwen2.5-coder:7b", displayName: "Qwen 2.5 Coder", isLocal: true, isFast: false, isCoding: true, supportsVision: false, supportsTools: true, contextLength: 32768),
            RoutingCandidate(id: "cloud:gemini:gemini-2.5-flash", displayName: "Gemini 2.5 Flash", isLocal: false, isFast: true, isCoding: false, supportsVision: true, supportsTools: true, contextLength: 128000)
        ]

        let quick = SmartModelRouter.chooseModel(prompt: "Hi there!", hasImages: false, hasWorkspace: false, estimatedPromptTokens: 20, prefersCodeMode: false, allowCloudFallback: true, candidates: candidates)
        XCTAssertEqual(quick?.modelID, "qwen3:4b")

        let vision = SmartModelRouter.chooseModel(prompt: "What is in this photo?", hasImages: true, hasWorkspace: false, estimatedPromptTokens: 600, prefersCodeMode: false, allowCloudFallback: true, candidates: candidates)
        XCTAssertEqual(vision?.modelID, "gemma4:12b")

        let code = SmartModelRouter.chooseModel(prompt: "Fix this bug in Swift", hasImages: false, hasWorkspace: true, estimatedPromptTokens: 800, prefersCodeMode: true, allowCloudFallback: true, candidates: candidates)
        XCTAssertEqual(code?.modelID, "qwen2.5-coder:7b")

        let huge = SmartModelRouter.chooseModel(prompt: "Analyze entire book", hasImages: false, hasWorkspace: false, estimatedPromptTokens: 45_000, prefersCodeMode: false, allowCloudFallback: true, candidates: candidates)
        XCTAssertEqual(huge?.modelID, "cloud:gemini:gemini-2.5-flash")
    }

    func testDiffHunkParserSplitsMultipleHunksAndBuildsSingleHunkPatch() {
        let diff = """
        diff --git a/App.swift b/App.swift
        --- a/App.swift
        +++ b/App.swift
        @@ -1,3 +1,3 @@
         let a = 1
        -let b = 2
        +let b = 20
         let c = 3
        @@ -10,3 +10,4 @@
         func hi() {
        +    print("hello")
             return
         }
        """
        let parsed = DiffHunkParser.parse(diff)
        XCTAssertEqual(parsed.hunks.count, 2)
        XCTAssertEqual(parsed.hunks[0].addedCount, 1)
        XCTAssertEqual(parsed.hunks[0].removedCount, 1)
        XCTAssertEqual(parsed.hunks[1].addedCount, 1)
        let single = parsed.patchForSingleHunk(parsed.hunks[1])
        XCTAssertTrue(single.contains("--- a/App.swift"))
        XCTAssertTrue(single.contains("@@ -10,3 +10,4 @@"))
        XCTAssertFalse(single.contains("let b = 20"))
    }

    func testSyncMergeEngineLWWConflictFreeMerging() {
        let idA = UUID(), idB = UUID(), idC = UUID()
        let t1 = Date(timeIntervalSince1970: 1000)
        let t2 = Date(timeIntervalSince1970: 2000)
        let local = [
            SyncedChatRecord(id: idA, customTitle: "Mac A", isPinned: false, updatedAt: t1, messages: [SyncedMessageRecord(id: UUID(), role: "user", content: "old")]),
            SyncedChatRecord(id: idB, customTitle: "Mac Only", isPinned: true, updatedAt: t2, messages: [])
        ]
        let remote = [
            SyncedChatRecord(id: idA, customTitle: "iPhone A Newer", isPinned: false, updatedAt: t2, messages: [SyncedMessageRecord(id: UUID(), role: "user", content: "new")]),
            SyncedChatRecord(id: idC, customTitle: "iPhone Only", isPinned: false, updatedAt: t1, messages: [])
        ]
        let merged = SyncMergeEngine.mergeChats(local: local, remote: remote)
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged.first(where: { $0.id == idA })?.customTitle, "iPhone A Newer")
        XCTAssertNotNil(merged.first(where: { $0.id == idB }))
        XCTAssertNotNil(merged.first(where: { $0.id == idC }))
    }

    func testSharedVisualCoreMermaidChartAndSanitizer() {
        let svg = SharedVisualCore.renderMermaidToSVG("flowchart TD\nA[Start] --> B[Mid] --> C[End]\nC --> A", darkMode: true)
        XCTAssertNotNil(svg)
        let dims = SharedVisualCore.parseSVGDimensions(svg!)
        XCTAssertGreaterThan(dims.height, 150)
        XCTAssertLessThan(dims.height, 600)

        let chart = SharedChartSpec.parse(#"{"type":"pie","title":"Budget","data":[{"label":"Food","value":400},{"label":"Rent","value":1800}]}"#)
        XCTAssertEqual(chart?.kind, "pie")
        XCTAssertEqual(chart?.points.count, 2)

        XCTAssertNotNil(SharedVisualCore.detectDrawingRequest(in: "draw parot"))
        XCTAssertNil(SharedVisualCore.detectDrawingRequest(in: "write python turtle code to draw a parrot"))
    }
}
