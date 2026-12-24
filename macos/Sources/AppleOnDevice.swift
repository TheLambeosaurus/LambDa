import Foundation
import AppKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Apple On-Device Intelligence (Hardware-Sandboxed FoundationModels)

enum AppleOnDeviceAvailability: Equatable, Sendable {
    case available
    case appleIntelligenceNotEnabled
    case deviceNotEligible
    case modelNotReady
    case unsupportedOS
    case unavailable(String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var shortBadge: String {
        switch self {
        case .available: return "Ready · On-Device"
        case .appleIntelligenceNotEnabled: return "Turn On Apple Intelligence"
        case .modelNotReady: return "Preparing Model…"
        case .deviceNotEligible: return "Requires Apple Silicon"
        case .unsupportedOS: return "Requires macOS 26+"
        case .unavailable: return "Unavailable"
        }
    }

    var detailMessage: String {
        switch self {
        case .available:
            return "Runs 100% inside Apple's on-device hardware sandbox with zero downloads, zero API keys, and zero cloud logging."
        case .appleIntelligenceNotEnabled:
            return "This Mac supports Apple's built-in private AI. Enable Apple Intelligence in System Settings → Apple Intelligence & Siri to use it."
        case .modelNotReady:
            return "Apple is still finishing the on-device model download in the background. Check back in a few minutes."
        case .deviceNotEligible:
            return "Apple On-Device Intelligence requires an Apple Silicon Mac (M1 or newer). You can still run private offline Ollama models below."
        case .unsupportedOS:
            return "Apple On-Device Intelligence requires macOS 26 or newer. Local Ollama models work offline on macOS 14+."
        case .unavailable(let reason):
            return reason
        }
    }

    var canOpenSystemSettings: Bool {
        if case .appleIntelligenceNotEnabled = self { return true }
        return false
    }
}

enum AppleOnDeviceEngine {
    static let modelID = "apple:on-device"
    static let displayName = "Apple On-Device"

    static func checkAvailability() -> AppleOnDeviceAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.appleIntelligenceNotEnabled):
                return .appleIntelligenceNotEnabled
            case .unavailable(.deviceNotEligible):
                return .deviceNotEligible
            case .unavailable(.modelNotReady):
                return .modelNotReady
            case .unavailable(let other):
                return .unavailable("Apple On-Device model is currently unavailable (\(other)).")
            }
        } else {
            return .unsupportedOS
        }
        #else
        return .unsupportedOS
        #endif
    }

    @MainActor static func openAppleIntelligenceSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Siri-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.Siri"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    /// Formats system guidance and recent chat turns to fit comfortably inside Apple's ~4K-token on-device window.
    static func buildPromptPayload(
        from transcript: [[String: Any]],
        maxSystemChars: Int = 1400,
        maxHistoryChars: Int = 6400
    ) -> (instructions: String, prompt: String, hadImages: Bool) {
        var systemParts: [String] = []
        var turns: [(role: String, text: String)] = []
        var hadImages = false

        for msg in transcript {
            guard let role = msg["role"] as? String else { continue }
            if let imgs = msg["images"] as? [String], !imgs.isEmpty {
                hadImages = true
            }
            let text = ((msg["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if role == "system" {
                if !text.isEmpty { systemParts.append(text) }
            } else if !text.isEmpty {
                turns.append((role: role, text: text))
            }
        }

        let rawSys = systemParts.joined(separator: "\n\n")
        let instructions = rawSys.isEmpty
            ? "You are LambDa, a helpful, clear, private AI assistant running completely on-device on macOS."
            : String(rawSys.prefix(maxSystemChars))

        guard let latest = turns.last else {
            return (instructions, "", hadImages)
        }
        if turns.count == 1 {
            return (instructions, String(latest.text.prefix(maxHistoryChars)), hadImages)
        }

        // Pack recent prior turns newest-first within character budget
        let latestBudget = min(latest.text.count, max(2400, maxHistoryChars / 2))
        let latestText = String(latest.text.prefix(latestBudget))
        var remaining = max(0, maxHistoryChars - latestText.count - 120)
        var priorLines: [String] = []

        for turn in turns.dropLast().reversed() {
            let speaker = turn.role == "user" ? "User" : "Assistant"
            let snippet = String(turn.text.prefix(1600))
            let line = "\(speaker): \(snippet)"
            if line.count > remaining { break }
            priorLines.append(line)
            remaining -= (line.count + 2)
        }

        if priorLines.isEmpty {
            return (instructions, latestText, hadImages)
        }

        let historyBlock = priorLines.reversed().joined(separator: "\n\n")
        let combined = """
        Recent conversation context:
        \(historyBlock)

        User's latest message:
        \(latestText)
        """
        return (instructions, combined, hadImages)
    }

    static func streamTurn(
        messages: [[String: Any]],
        maxTokens: Int,
        temperature: Double,
        onContent: @MainActor (String) -> Void
    ) async throws -> TurnResult {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw ChatIssue.message(AppleOnDeviceAvailability.unsupportedOS.detailMessage)
        }

        let avail = checkAvailability()
        guard avail.isAvailable else {
            throw ChatIssue.message(avail.detailMessage)
        }

        let payload = buildPromptPayload(from: messages)
        if payload.hadImages {
            throw ChatIssue.message("Apple On-Device currently supports text only. Switch to a local Vision model (like Gemma 4 12B or Qwen 3.5 9B) to analyze images privately.")
        }
        guard !payload.prompt.isEmpty else {
            throw ChatIssue.message("Enter a message to send to Apple On-Device.")
        }

        let startTime = Date()
        let session = LanguageModelSession(
            model: .default,
            instructions: Instructions(payload.instructions)
        )
        let clampedMax = max(128, min(maxTokens, 1600))
        let options = GenerationOptions(
            temperature: max(0.0, min(1.0, temperature)),
            maximumResponseTokens: clampedMax
        )

        var previous = ""
        do {
            let stream = session.streamResponse(to: payload.prompt, options: options)
            for try await snapshot in stream {
                try Task.checkCancellation()
                let current = snapshot.content
                if current.hasPrefix(previous) {
                    let delta = String(current.dropFirst(previous.count))
                    if !delta.isEmpty {
                        await onContent(delta)
                    }
                } else if !current.isEmpty {
                    // Rare snapshot revision fallback: emit suffix beyond common prefix
                    let commonCount = zip(previous, current).prefix(while: { $0 == $1 }).count
                    let tail = String(current.dropFirst(commonCount))
                    if !tail.isEmpty {
                        await onContent(tail)
                    }
                }
                previous = current
            }
        } catch let err as LanguageModelSession.GenerationError {
            switch err {
            case .exceededContextWindowSize:
                throw ChatIssue.message("This conversation is longer than Apple On-Device's built-in memory window. Start a New Chat, use /compact, or switch to a local Ollama model for long coding threads.")
            case .assetsUnavailable:
                throw ChatIssue.message("Apple On-Device model assets are still downloading. Try again shortly or pick a local Ollama model.")
            case .guardrailViolation, .refusal:
                throw ChatIssue.message("Apple's built-in on-device safety filter declined this prompt. Rephrase or switch to a local Ollama model.")
            case .unsupportedLanguageOrLocale:
                throw ChatIssue.message("This language isn't currently supported by Apple On-Device. Switch to a local Ollama model.")
            case .rateLimited, .concurrentRequests:
                throw ChatIssue.message("Apple On-Device is busy with another request. Wait a moment and try again.")
            default:
                throw ChatIssue.message("Apple On-Device error: \(err.localizedDescription)")
            }
        } catch {
            if Task.isCancelled { throw error }
            throw ChatIssue.message("Apple On-Device could not finish: \(error.localizedDescription)")
        }

        let elapsedNS = Int64(Date().timeIntervalSince(startTime) * 1_000_000_000.0)
        let cleaned = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        let estTokens = max(1, cleaned.count / 4)

        return TurnResult(
            content: cleaned,
            thinking: "",
            toolCalls: [],
            evalCount: estTokens,
            evalDurationNS: elapsedNS
        )
        #else
        throw ChatIssue.message("Apple On-Device requires macOS 26+ built with the FoundationModels SDK.")
        #endif
    }
}
