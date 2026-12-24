import XCTest
@testable import LambDaCore

final class ReliabilityCoreTests: XCTestCase {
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

    func testLogRedactorScrubsProviderKeysAndBearerTokens() {
        let raw = "Error calling https://api?key=AIzaSyA1234567890123456789012345 with Authorization: Bearer sk-or-v1-abcdef12345678901234 and gsk_secretkey1234567890 and {\"password\": \"hunter2\"}"
        let clean = LogRedactor.scrub(raw)
        XCTAssertFalse(clean.contains("AIzaSyA1234567890123456789012345"))
        XCTAssertFalse(clean.contains("sk-or-v1-abcdef12345678901234"))
        XCTAssertFalse(clean.contains("gsk_secretkey1234567890"))
        XCTAssertFalse(clean.contains("hunter2"))
        XCTAssertTrue(clean.contains("[REDACTED]"))
    }

    func testContextBudgetPrunesOlderLargeToolOutputsOnly() {
        let big1 = "URL: https://example.com/step1\nTitle: Step 1\n" + String(repeating: "A", count: 1200)
        let big2 = "URL: https://example.com/step2\nTitle: Step 2\n" + String(repeating: "B", count: 1200)
        let big3 = "URL: https://example.com/step3\nTitle: Step 3\n" + String(repeating: "C", count: 1200)
        let transcript: [[String: Any]] = [
            ["role": "system", "content": "sys"],
            ["role": "tool", "tool_name": "browser_open", "content": big1],
            ["role": "tool", "tool_name": "browser_click", "content": big2],
            ["role": "tool", "tool_name": "browser_inspect", "content": big3]
        ]

        let pruned = ContextBudget.pruneOlderToolOutputs(in: transcript, keepLatestFull: 2)
        let c1 = (pruned[1]["content"] as? String) ?? ""
        let c2 = (pruned[2]["content"] as? String) ?? ""
        let c3 = (pruned[3]["content"] as? String) ?? ""

        XCTAssertTrue(c1.contains("compacted to save context"))
        XCTAssertTrue(c1.count < 400)
        XCTAssertEqual(c2, big2)
        XCTAssertEqual(c3, big3)
    }

    func testToolCallValidatorRejectsMalformedJSONAndMissingRequiredArgs() {
        let schemas: [[String: Any]] = [[
            "type": "function",
            "function": [
                "name": "read_file",
                "parameters": [
                    "type": "object",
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

        let ok = ToolCallValidator.validate(name: "read_file", arguments: ["path": "README.md"], parseError: nil, schemas: schemas)
        XCTAssertTrue(ok.isValid)

        let badClick = ToolCallValidator.validate(name: "browser_click", arguments: [:], parseError: nil, schemas: [])
        XCTAssertFalse(badClick.isValid)
        let okClick = ToolCallValidator.validate(name: "browser_click", arguments: ["element_id": 3], parseError: nil, schemas: [])
        XCTAssertTrue(okClick.isValid)
    }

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

    func testStreamRetryPolicyAndWatchdog() async {
        XCTAssertTrue(StreamRetryPolicy.isRetryableHTTPStatus(429))
        XCTAssertTrue(StreamRetryPolicy.isRetryableHTTPStatus(503))
        XCTAssertFalse(StreamRetryPolicy.isRetryableHTTPStatus(401))
        XCTAssertEqual(StreamRetryPolicy.backoffSeconds(attempt: 0, retryAfterHeader: "2"), 2.0)

        let wd = StreamStallWatchdog()
        let exp = expectation(description: "Watchdog stalls")
        wd.start(initialTimeoutSeconds: 0.4, interTokenTimeoutSeconds: 0.4) {
            exp.fulfill()
        }
        await fulfillment(of: [exp], timeout: 2.0)
        XCTAssertTrue(wd.didStall)
        wd.stop()
    }
}
