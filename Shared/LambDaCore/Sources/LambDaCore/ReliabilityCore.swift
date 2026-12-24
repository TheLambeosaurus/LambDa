import Foundation

// MARK: - Streaming <think> Tag Splitter (Shared macOS & iOS)

public struct ThinkTagSplitter: Sendable {
    private var inThink = false
    private var pending = ""

    public init() {}

    public mutating func push(_ chunk: String) -> (thinking: String, content: String) {
        pending += chunk
        var outThink = ""
        var outContent = ""

        while !pending.isEmpty {
            if inThink {
                if let closeRange = pending.range(of: "</think>") {
                    outThink += String(pending[..<closeRange.lowerBound])
                    pending = String(pending[closeRange.upperBound...])
                    inThink = false
                    while let first = pending.first, first.isNewline {
                        pending.removeFirst()
                    }
                } else {
                    let keep = min(8, pending.count)
                    let cut = pending.index(pending.endIndex, offsetBy: -keep)
                    if cut > pending.startIndex {
                        outThink += String(pending[..<cut])
                        pending = String(pending[cut...])
                    }
                    break
                }
            } else {
                if let openRange = pending.range(of: "<think>") {
                    outContent += String(pending[..<openRange.lowerBound])
                    pending = String(pending[openRange.upperBound...])
                    inThink = true
                } else if let orphanClose = pending.range(of: "</think>") {
                    outThink += String(pending[..<orphanClose.lowerBound])
                    pending = String(pending[orphanClose.upperBound...])
                    while let first = pending.first, first.isNewline {
                        pending.removeFirst()
                    }
                } else {
                    let keep = min(8, pending.count)
                    let cut = pending.index(pending.endIndex, offsetBy: -keep)
                    if cut > pending.startIndex {
                        outContent += String(pending[..<cut])
                        pending = String(pending[cut...])
                    }
                    break
                }
            }
        }
        return (outThink, outContent)
    }

    public mutating func flush() -> (thinking: String, content: String) {
        let rem = pending
        pending = ""
        if inThink { return (rem, "") }
        return ("", rem)
    }
}

// MARK: - Diagnostic Log Redactor (Never Leak API Keys, Tokens or Passwords)

public enum LogRedactor {
    private static let patterns: [NSRegularExpression] = {
        let raw = [
            #"AIza[0-9A-Za-z_\-]{20,}"#,
            #"sk-or-v1-[0-9A-Za-z]{16,}"#,
            #"sk-[0-9A-Za-z_\-]{16,}"#,
            #"gsk_[0-9A-Za-z]{16,}"#,
            #"github_pat_[0-9A-Za-z_]{16,}"#,
            #"ghp_[0-9A-Za-z]{16,}"#,
            #"csk-[0-9A-Za-z]{16,}"#,
            #"Bearer\s+[0-9A-Za-z._\-]{12,}"#,
            #"Basic\s+[A-Za-z0-9+/=]{12,}"#,
            #"(?i)("(?:api_?key|token|password|secret|authorization)"\s*:\s*")[^"]*(")"#,
            #"(?i)((?:api_?key|key|token|password|secret)=)[^\s&"']+"#
        ]
        return raw.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    public static func scrub(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        var out = input
        for (idx, rx) in patterns.enumerated() {
            let range = NSRange(location: 0, length: (out as NSString).length)
            if idx == 9 {
                out = rx.stringByReplacingMatches(in: out, range: range, withTemplate: "$1[REDACTED]$2")
            } else if idx == 10 {
                out = rx.stringByReplacingMatches(in: out, range: range, withTemplate: "$1[REDACTED]")
            } else {
                out = rx.stringByReplacingMatches(in: out, range: range, withTemplate: "[REDACTED]")
            }
        }
        return out
    }
}

// MARK: - Token-Aware Context Budgeting & Older Tool/Browser Snapshot Pruning

public enum ContextBudget {
    /// Conservative English/code token estimate (~3.5 chars per token + framing overhead).
    public static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return max(1, (text.utf8.count + 3) / 4 + text.utf8.count / 24)
    }

    public static func estimateSchemaTokens(_ schemas: [[String: Any]]) -> Int {
        guard !schemas.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: schemas),
              let str = String(data: data, encoding: .utf8) else {
            return 0
        }
        return estimateTokens(str) + schemas.count * 12
    }

    public static func estimateMessageTokens(_ msg: [String: Any]) -> Int {
        var total = 8
        if let content = msg["content"] as? String {
            total += estimateTokens(content)
        }
        if let calls = msg["tool_calls"],
           let data = try? JSONSerialization.data(withJSONObject: calls),
           let str = String(data: data, encoding: .utf8) {
            total += estimateTokens(str)
        }
        if let imgs = msg["images"] as? [String], !imgs.isEmpty {
            total += imgs.count * 512
        }
        return total
    }

    public static func estimateTranscriptTokens(_ messages: [[String: Any]], schemas: [[String: Any]] = []) -> Int {
        messages.reduce(0) { $0 + estimateMessageTokens($1) } + estimateSchemaTokens(schemas)
    }

    /// Compresses older large `role == "tool"` outputs (such as multi-KB browser DOM snapshots or file reads)
    /// into crisp 2-line summaries while preserving the latest `keepLatestFull` tool outputs completely intact.
    public static func pruneOlderToolOutputs(
        in transcript: [[String: Any]],
        keepLatestFull: Int = 2,
        largeThresholdChars: Int = 650
    ) -> [[String: Any]] {
        let toolIndices = transcript.enumerated().compactMap { idx, msg in
            (msg["role"] as? String) == "tool" ? idx : nil
        }
        guard toolIndices.count > keepLatestFull else { return transcript }

        let pruneSet = Set(toolIndices.dropLast(keepLatestFull))
        var out = transcript
        for idx in pruneSet {
            guard let content = out[idx]["content"] as? String, content.count > largeThresholdChars else { continue }
            let toolName = (out[idx]["tool_name"] as? String) ?? "tool"
            out[idx]["content"] = summarizeToolOutput(content, toolName: toolName)
        }
        return out
    }

    public static func summarizeToolOutput(_ content: String, toolName: String) -> String {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }
        var highlights: [String] = []
        if let first = lines.first { highlights.append(String(first.prefix(120))) }
        for line in lines.dropFirst() {
            if line.hasPrefix("URL:") || line.hasPrefix("Title:") || line.hasPrefix("Exit") || line.hasPrefix("⚠️") || line.hasPrefix("Error") || line.hasPrefix("Clicked") || line.hasPrefix("Selected") {
                highlights.append(String(line.prefix(120)))
            }
            if highlights.count >= 3 { break }
        }
        let body = highlights.isEmpty ? String(content.prefix(160)) : highlights.joined(separator: " | ")
        return "[Earlier \(toolName) output compacted to save context (\(content.count) chars): \(body)]"
    }
}

// MARK: - Strict Tool-Call Argument Validator

public enum ToolCallValidator {
    public struct ValidationResult: Equatable, Sendable {
        public var isValid: Bool
        public var errorMessage: String?

        public init(isValid: Bool, errorMessage: String? = nil) {
            self.isValid = isValid
            self.errorMessage = errorMessage
        }
    }

    public static func validate(
        name: String,
        arguments: [String: Any],
        parseError: String?,
        schemas: [[String: Any]]
    ) -> ValidationResult {
        if let parseError, !parseError.isEmpty {
            return ValidationResult(
                isValid: false,
                errorMessage: "VALIDATION ERROR for `\(name)`: Arguments JSON could not be parsed (\(parseError)). Retry calling `\(name)` with valid JSON object arguments."
            )
        }

        // Extra guard for browser_click: needs either element_id or non-empty text
        if name == "browser_click" {
            let hasID = arguments["element_id"] != nil && !(arguments["element_id"] is NSNull)
            let hasText = (arguments["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if !hasID && !hasText {
                return ValidationResult(
                    isValid: false,
                    errorMessage: "VALIDATION ERROR for `browser_click`: Provide either `element_id` (integer from browser_inspect) or `text` (visible button/link text)."
                )
            }
        }

        // Look up schema by function name if registered
        guard let matched = schemas.first(where: {
            (($0["function"] as? [String: Any])?["name"] as? String) == name
        }),
        let fn = matched["function"] as? [String: Any],
        let params = fn["parameters"] as? [String: Any] else {
            return ValidationResult(isValid: true)
        }

        let required = (params["required"] as? [String]) ?? []
        var missing: [String] = []
        for reqKey in required {
            guard let val = arguments[reqKey], !(val is NSNull) else {
                missing.append(reqKey)
                continue
            }
            if let s = val as? String, s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                missing.append(reqKey)
            }
        }

        if !missing.isEmpty {
            return ValidationResult(
                isValid: false,
                errorMessage: "VALIDATION ERROR for `\(name)`: Missing required parameter(s): \(missing.joined(separator: ", ")). Please provide all required arguments and try again."
            )
        }

        // Validate integer-typed parameters when provided (reject non-numeric strings like "abc")
        if let props = params["properties"] as? [String: [String: Any]] {
            for (paramName, spec) in props {
                guard (spec["type"] as? String) == "integer",
                      let rawVal = arguments[paramName],
                      !(rawVal is NSNull) else { continue }
                let isValidInt: Bool
                if rawVal is Int {
                    isValidInt = true
                } else if let d = rawVal as? Double {
                    isValidInt = d.isFinite && d.rounded() == d
                } else if let s = rawVal as? String {
                    isValidInt = Int(s.trimmingCharacters(in: .whitespaces)) != nil
                } else {
                    isValidInt = false
                }
                if !isValidInt {
                    return ValidationResult(
                        isValid: false,
                        errorMessage: "VALIDATION ERROR for `\(name)`: Parameter `\(paramName)` must be an integer, got '\(rawVal)'. Retry with a valid integer."
                    )
                }
            }
        }

        return ValidationResult(isValid: true)
    }
}

// MARK: - Agent Tool Loop Detector

public struct ToolLoopDetector: Sendable {
    private struct Entry: Sendable {
        var signature: String
        var failed: Bool
        var stateHash: String
    }

    private var history: [Entry] = []

    public init() {}

    public static func canonicalSignature(name: String, arguments: [String: Any]) -> String {
        let argsStr: String
        if JSONSerialization.isValidJSONObject(arguments),
           let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]),
           let s = String(data: data, encoding: .utf8) {
            argsStr = s
        } else {
            argsStr = "\(arguments.keys.sorted())"
        }
        return "\(name)::\(argsStr)"
    }

    /// Records a tool call outcome and returns a loop-breaker directive if the model is stuck repeating itself.
    public mutating func recordAndCheck(
        name: String,
        arguments: [String: Any],
        failed: Bool,
        stateSignature: String = ""
    ) -> String? {
        let sig = Self.canonicalSignature(name: name, arguments: arguments)
        history.append(Entry(signature: sig, failed: failed, stateHash: stateSignature))
        if history.count > 64 {
            history.removeFirst(history.count - 64)
        }

        // 1. Exact same call failed 2 times in a row -> force pivot
        if history.count >= 2 {
            let a = history[history.count - 1]
            let b = history[history.count - 2]
            if a.signature == b.signature && a.failed && b.failed {
                return "LOOP GUARD: `\(name)` failed twice in a row with identical arguments. Do NOT repeat the exact same call — change your approach, inspect the current state, or ask the user for help."
            }
        }

        // 2. Exact same call ran 3 times consecutively with identical page/state -> stuck loop
        if history.count >= 3 {
            let a = history[history.count - 1]
            let b = history[history.count - 2]
            let c = history[history.count - 3]
            if a.signature == b.signature && b.signature == c.signature && a.stateHash == b.stateHash && b.stateHash == c.stateHash {
                return "LOOP GUARD: You repeated `\(name)` 3 times with no state change. Stop retrying this step — summarize what you observe or call `browser_wait_for_user` if human action is required."
            }
        }

        return nil
    }
}

// MARK: - Stream Retry Policy & Inter-Token Stall Watchdog

public enum StreamRetryPolicy {
    public static func isRetryableHTTPStatus(_ status: Int) -> Bool {
        status == 408 || status == 429 || (500...504).contains(status)
    }

    public static func backoffSeconds(attempt: Int, retryAfterHeader: String?) -> Double {
        if let raw = retryAfterHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
           let secs = Double(raw), secs > 0 {
            return min(8.0, max(0.5, secs))
        }
        switch attempt {
        case 0: return 1.2
        case 1: return 2.8
        default: return 4.5
        }
    }
}

public final class StreamStallWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTick = Date()
    private var receivedFirstByte = false
    private var stalledFlag = false
    private var monitorTask: Task<Void, Never>?

    public init() {}

    public func tick() {
        lock.lock()
        lastTick = Date()
        receivedFirstByte = true
        lock.unlock()
    }

    public var didStall: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stalledFlag
    }

    public func start(
        initialTimeoutSeconds: Double,
        interTokenTimeoutSeconds: Double,
        onStall: @escaping @Sendable () -> Void
    ) {
        lock.lock()
        lastTick = Date()
        receivedFirstByte = false
        stalledFlag = false
        lock.unlock()

        monitorTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                let (elapsed, gotFirst): (TimeInterval, Bool) = self.lock.withLock {
                    (Date().timeIntervalSince(self.lastTick), self.receivedFirstByte)
                }
                let limit = gotFirst ? interTokenTimeoutSeconds : initialTimeoutSeconds
                if elapsed >= limit {
                    self.lock.withLock {
                        self.stalledFlag = true
                    }
                    onStall()
                    return
                }
            }
        }
    }

    public func stop() {
        monitorTask?.cancel()
        monitorTask = nil
    }
}
