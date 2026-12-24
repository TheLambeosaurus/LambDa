import XCTest
@testable import LambDaCore

final class ReliabilityCoreTests: XCTestCase {

    // MARK: - ThinkTagSplitter

    func testThinkTagSplitterAcrossSplitChunks() {
        var splitter = ThinkTagSplitter()
        let p1 = splitter.push("Intro <thi")
        let p2 = splitter.push("nk>step one</th")
        let p3 = splitter.push("ink>\n\nFinal answer.")
        let p4 = splitter.flush()

        let think = p1.thinking + p2.thinking + p3.thinking + p4.thinking
        let content = p1.content + p2.content + p3.content + p4.content
        XCTAssertEqual(think, "step one")
        XCTAssertEqual(content, "Intro Final answer.")
    }

    func testThinkTagSplitterOrphanCloseTagAndCRLF() {
        var splitter = ThinkTagSplitter()
        let p1 = splitter.push("implicit reasoning</think>\r\n\nVisible reply")
        let p2 = splitter.flush()
        XCTAssertEqual(p1.thinking + p2.thinking, "implicit reasoning")
        XCTAssertEqual(p1.content + p2.content, "Visible reply")
    }

    func testThinkTagSplitterMultipleBlocksAndUnclosedFlush() {
        var splitter = ThinkTagSplitter()
        let a = splitter.push("<think>first</think>\nMid <think>second still open")
        let b = splitter.flush()
        XCTAssertEqual(a.thinking + b.thinking, "firstsecond still open")
        XCTAssertEqual(a.content + b.content, "Mid ")
    }

    func testThinkTagSplitterUnicodeAndEmptyChunks() {
        var splitter = ThinkTagSplitter()
        let e = splitter.push("")
        XCTAssertEqual(e.thinking, "")
        XCTAssertEqual(e.content, "")
        let u1 = splitter.push("🐑 <think>思考中")
        let u2 = splitter.push("✨</think>\nDone λ!")
        let u3 = splitter.flush()
        XCTAssertEqual(u1.thinking + u2.thinking + u3.thinking, "思考中✨")
        XCTAssertEqual(u1.content + u2.content + u3.content, "🐑 Done λ!")
    }

    // MARK: - LogRedactor

    func testLogRedactorScrubsAllProviderKeysAndSecrets() {
        let samples = [
            "AIzaSyA1234567890123456789012345",
            "sk-or-v1-abcdef12345678901234",
            "sk-proj-1234567890abcdef123456",
            "gsk_secretkey1234567890",
            "github_pat_11AAABBBCCC1234567890",
            "ghp_1234567890abcdef123456",
            "csk-1234567890abcdef1234",
            "dXNlcjpwYXNzMTIzNDU2Nzg=",
            "hunter2",
            "topsecret99"
        ]
        let raw = """
        GET https://api.example.com?api_key=\(samples[0])&token=\(samples[9])
        Authorization: Bearer \(samples[1])
        Authorization: Basic \(samples[7])
        Keys: \(samples[2]) \(samples[3]) \(samples[4]) \(samples[5]) \(samples[6])
        JSON: {"password": "\(samples[8])", "api_key": "inline_secret_value"}
        """
        let clean = LogRedactor.scrub(raw)
        for secret in samples {
            XCTAssertFalse(clean.contains(secret), "Secret leaked: \(secret)")
        }
        XCTAssertFalse(clean.contains("inline_secret_value"))
        XCTAssertTrue(clean.contains("[REDACTED]"))
    }

    func testLogRedactorPreservesHarmlessText() {
        let benign = "LambDa v4.0 running gemma4:12b on macOS 26.7 with 16 GB RAM (0 errors)"
        XCTAssertEqual(LogRedactor.scrub(benign), benign)
        XCTAssertEqual(LogRedactor.scrub(""), "")
    }

    // MARK: - ContextBudget

    func testContextBudgetEstimatesTokensAndImages() {
        XCTAssertEqual(ContextBudget.estimateTokens(""), 0)
        XCTAssertGreaterThan(ContextBudget.estimateTokens("hello world"), 0)
        let asciiToks = ContextBudget.estimateTokens(String(repeating: "a", count: 100))
        let utf8Toks = ContextBudget.estimateTokens(String(repeating: "漢", count: 100))
        XCTAssertGreaterThan(utf8Toks, asciiToks, "Multibyte UTF-8 text should estimate higher token cost")

        let textMsg: [String: Any] = ["role": "user", "content": "hi"]
        let imgMsg: [String: Any] = ["role": "user", "content": "hi", "images": ["img1", "img2"]]
        XCTAssertEqual(ContextBudget.estimateMessageTokens(imgMsg) - ContextBudget.estimateMessageTokens(textMsg), 1024)

        let schemas: [[String: Any]] = [["type": "function", "function": ["name": "read_file"]]]
        XCTAssertGreaterThan(ContextBudget.estimateSchemaTokens(schemas), 0)
        XCTAssertGreaterThan(ContextBudget.estimateTranscriptTokens([textMsg], schemas: schemas), ContextBudget.estimateMessageTokens(textMsg))
    }

    func testContextBudgetPrunesOlderLargeToolOutputsOnly() {
        let big1 = "URL: https://example.com/step1\nTitle: Step 1\n" + String(repeating: "A", count: 1200)
        let smallTool = "Exit 0: ok"
        let big2 = "URL: https://example.com/step2\nTitle: Step 2\n" + String(repeating: "B", count: 1200)
        let big3 = "URL: https://example.com/step3\nTitle: Step 3\n" + String(repeating: "C", count: 1200)
        let transcript: [[String: Any]] = [
            ["role": "system", "content": "sys"],
            ["role": "tool", "tool_name": "browser_open", "content": big1],
            ["role": "tool", "tool_name": "run_command", "content": smallTool],
            ["role": "tool", "tool_name": "browser_click", "content": big2],
            ["role": "tool", "tool_name": "browser_inspect", "content": big3]
        ]

        let pruned = ContextBudget.pruneOlderToolOutputs(in: transcript, keepLatestFull: 2)
        let c1 = (pruned[1]["content"] as? String) ?? ""
        let cSmall = (pruned[2]["content"] as? String) ?? ""
        let c2 = (pruned[3]["content"] as? String) ?? ""
        let c3 = (pruned[4]["content"] as? String) ?? ""

        XCTAssertTrue(c1.contains("compacted to save context"))
        XCTAssertTrue(c1.contains("Step 1"))
        XCTAssertLessThan(c1.count, 400)
        XCTAssertEqual(cSmall, smallTool, "Small older tool outputs below threshold stay untouched")
        XCTAssertEqual(c2, big2)
        XCTAssertEqual(c3, big3)
    }

    func testContextBudgetNoOpWhenFewerToolsThanKeepCount() {
        let big = String(repeating: "X", count: 2000)
        let transcript: [[String: Any]] = [
            ["role": "tool", "tool_name": "read_file", "content": big]
        ]
        let out = ContextBudget.pruneOlderToolOutputs(in: transcript, keepLatestFull: 2)
        XCTAssertEqual(out[0]["content"] as? String, big)
    }

    // MARK: - ToolCallValidator

    func testToolCallValidatorRejectsMalformedJSONMissingAndWhitespaceArgs() {
        let schemas: [[String: Any]] = [[
            "type": "function",
            "function": [
                "name": "read_file",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string"],
                        "start_line": ["type": "integer"]
                    ],
                    "required": ["path"]
                ]
            ]
        ]]

        let parseBad = ToolCallValidator.validate(name: "read_file", arguments: [:], parseError: "Unexpected EOF", schemas: schemas)
        XCTAssertFalse(parseBad.isValid)
        XCTAssertTrue(parseBad.errorMessage?.contains("could not be parsed") == true)

        let missingReq = ToolCallValidator.validate(name: "read_file", arguments: [:], parseError: nil, schemas: schemas)
        XCTAssertFalse(missingReq.isValid)
        XCTAssertTrue(missingReq.errorMessage?.contains("path") == true)

        let whitespaceReq = ToolCallValidator.validate(name: "read_file", arguments: ["path": "   \n  "], parseError: nil, schemas: schemas)
        XCTAssertFalse(whitespaceReq.isValid)

        let nullReq = ToolCallValidator.validate(name: "read_file", arguments: ["path": NSNull()], parseError: nil, schemas: schemas)
        XCTAssertFalse(nullReq.isValid)

        let ok = ToolCallValidator.validate(name: "read_file", arguments: ["path": "README.md", "start_line": 10], parseError: nil, schemas: schemas)
        XCTAssertTrue(ok.isValid)
    }

    func testToolCallValidatorValidatesIntegerTypesAndBrowserClickGuard() {
        let schemas: [[String: Any]] = [[
            "type": "function",
            "function": [
                "name": "browser_type",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "element_id": ["type": "integer"],
                        "text": ["type": "string"]
                    ],
                    "required": ["element_id", "text"]
                ]
            ]
        ]]

        XCTAssertFalse(ToolCallValidator.validate(name: "browser_type", arguments: ["element_id": "abc", "text": "hi"], parseError: nil, schemas: schemas).isValid)
        XCTAssertFalse(ToolCallValidator.validate(name: "browser_type", arguments: ["element_id": 2.5, "text": "hi"], parseError: nil, schemas: schemas).isValid)
        XCTAssertTrue(ToolCallValidator.validate(name: "browser_type", arguments: ["element_id": "7", "text": "hi"], parseError: nil, schemas: schemas).isValid)
        XCTAssertTrue(ToolCallValidator.validate(name: "browser_type", arguments: ["element_id": 7.0, "text": "hi"], parseError: nil, schemas: schemas).isValid)

        // browser_click guard fires even when schemas array is empty
        XCTAssertFalse(ToolCallValidator.validate(name: "browser_click", arguments: [:], parseError: nil, schemas: []).isValid)
        XCTAssertFalse(ToolCallValidator.validate(name: "browser_click", arguments: ["text": "   "], parseError: nil, schemas: []).isValid)
        XCTAssertTrue(ToolCallValidator.validate(name: "browser_click", arguments: ["element_id": 3], parseError: nil, schemas: []).isValid)
        XCTAssertTrue(ToolCallValidator.validate(name: "browser_click", arguments: ["text": "Refund"], parseError: nil, schemas: []).isValid)
    }

    // MARK: - ToolLoopDetector

    func testToolLoopDetectorBreaksDuplicateFailuresAndUnchangedRepeats() {
        var det = ToolLoopDetector()
        XCTAssertNil(det.recordAndCheck(name: "browser_click", arguments: ["element_id": 4], failed: true, stateSignature: "s1"))
        let failLoop = det.recordAndCheck(name: "browser_click", arguments: ["element_id": 4], failed: true, stateSignature: "s1")
        XCTAssertNotNil(failLoop)
        XCTAssertTrue(failLoop?.contains("LOOP GUARD") == true)

        var det2 = ToolLoopDetector()
        XCTAssertNil(det2.recordAndCheck(name: "browser_scroll", arguments: ["direction": "down"], failed: false, stateSignature: "same"))
        XCTAssertNil(det2.recordAndCheck(name: "browser_scroll", arguments: ["direction": "down"], failed: false, stateSignature: "same"))
        let repeatLoop = det2.recordAndCheck(name: "browser_scroll", arguments: ["direction": "down"], failed: false, stateSignature: "same")
        XCTAssertNotNil(repeatLoop)
        XCTAssertTrue(repeatLoop?.contains("3 times") == true)
    }

    func testToolLoopDetectorAllowsProgressingStateAndIsKeyOrderIndependent() {
        // Canonical signature must not depend on dictionary key insertion order
        let sig1 = ToolLoopDetector.canonicalSignature(name: "edit_file", arguments: ["a": 1, "b": "x"])
        let sig2 = ToolLoopDetector.canonicalSignature(name: "edit_file", arguments: ["b": "x", "a": 1])
        XCTAssertEqual(sig1, sig2)

        // Scrolling 3 times WITH changing page state must NOT trigger loop guard
        var det = ToolLoopDetector()
        XCTAssertNil(det.recordAndCheck(name: "browser_scroll", arguments: ["direction": "down"], failed: false, stateSignature: "scroll=20%"))
        XCTAssertNil(det.recordAndCheck(name: "browser_scroll", arguments: ["direction": "down"], failed: false, stateSignature: "scroll=55%"))
        XCTAssertNil(det.recordAndCheck(name: "browser_scroll", arguments: ["direction": "down"], failed: false, stateSignature: "scroll=90%"))

        // Stress test history cap (100 distinct calls never crash or stall)
        for i in 0..<100 {
            XCTAssertNil(det.recordAndCheck(name: "read_file", arguments: ["path": "file\(i).swift"], failed: false, stateSignature: "ok\(i)"))
        }
    }

    // MARK: - StreamRetryPolicy & StreamStallWatchdog

    func testStreamRetryPolicyStatusesAndBackoffClamping() {
        for status in [408, 429, 500, 502, 503, 504] {
            XCTAssertTrue(StreamRetryPolicy.isRetryableHTTPStatus(status), "Expected \(status) retryable")
        }
        for status in [200, 201, 400, 401, 403, 404, 422] {
            XCTAssertFalse(StreamRetryPolicy.isRetryableHTTPStatus(status), "Expected \(status) non-retryable")
        }
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 0, retryAfterHeader: "0.1"), 0.5)
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 0, retryAfterHeader: "60"), 8.0)
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 0, retryAfterHeader: "2"), 2.0)
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 0, retryAfterHeader: "not-a-number"), 1.2)
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 1, retryAfterHeader: nil), 2.8)
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 2, retryAfterHeader: nil), 4.5)
    }

    func testStreamStallWatchdogTickResetsAndStopPreventsFiring() async {
        // 1. Firing on stall
        let wd = StreamStallWatchdog()
        let exp = expectation(description: "Watchdog stalls")
        wd.start(initialTimeoutSeconds: 0.4, interTokenTimeoutSeconds: 0.4) {
            exp.fulfill()
        }
        await fulfillment(of: [exp], timeout: 2.0)
        XCTAssertTrue(wd.didStall)
        wd.stop()

        // 2. Active ticks keep watchdog alive, and stop() prevents post-stop firing
        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func set() { lock.withLock { value = true } }
            func get() -> Bool { lock.withLock { value } }
        }
        let wd2 = StreamStallWatchdog()
        let fired = FlagBox()
        wd2.start(initialTimeoutSeconds: 0.6, interTokenTimeoutSeconds: 0.6) {
            fired.set()
        }
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(200))
            wd2.tick()
        }
        wd2.stop()
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(fired.get())
        XCTAssertFalse(wd2.didStall)
    }
}
