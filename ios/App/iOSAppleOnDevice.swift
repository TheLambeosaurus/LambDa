import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Apple On-Device Intelligence for iPhone & iPad (iOS 26+ Hardware Sandbox)

enum IOSAppleOnDeviceAvailability: Equatable, Sendable {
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
        case .deviceNotEligible: return "iPhone 15 Pro / 16+ Needed"
        case .unsupportedOS: return "Requires iOS 26+"
        case .unavailable: return "Unavailable"
        }
    }

    var friendlyDetail: String {
        switch self {
        case .available:
            return "Runs 100% privately inside your iPhone — works even in Airplane Mode with zero downloads, zero accounts, and zero cloud logging."
        case .appleIntelligenceNotEnabled:
            return "Your iPhone supports built-in private AI! Open iPhone Settings → Apple Intelligence & Siri and turn on Apple Intelligence."
        case .modelNotReady:
            return "iOS is still finishing the private on-device model download in the background. Try again in a few minutes."
        case .deviceNotEligible:
            return "Built-in Apple On-Device AI requires iPhone 15 Pro, iPhone 16/17, or an M-series iPad. You can still connect privately to your Home Mac over Wi-Fi or use Free Online AI below."
        case .unsupportedOS:
            return "Built-in Apple On-Device AI requires iOS 26 or newer. Home Mac Wi-Fi and Free Online AI work on iOS 17+."
        case .unavailable(let detail):
            return detail
        }
    }
}

enum IOSAppleOnDeviceEngine {
    static func checkAvailability() -> IOSAppleOnDeviceAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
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
                return .unavailable("Apple On-Device AI is unavailable (\(other)).")
            }
        } else {
            return .unsupportedOS
        }
        #else
        return .unsupportedOS
        #endif
    }

    static func streamReply(
        systemPrompt: String,
        history: [IOSMessage],
        temperature: Double,
        onDelta: @MainActor (String) -> Void
    ) async throws {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            throw LambDaIssue.message(IOSAppleOnDeviceAvailability.unsupportedOS.friendlyDetail)
        }

        let avail = checkAvailability()
        guard avail.isAvailable else {
            throw LambDaIssue.message(avail.friendlyDetail)
        }

        if history.last?.imageBase64 != nil {
            throw LambDaIssue.message("Apple On-Device handles text only right now. Switch to Home Mac (Gemma 4) or Gemini to ask about photos.")
        }

        guard let latest = history.last else {
            throw LambDaIssue.message("Type or dictate a question first.")
        }

        let cleanInstructions = String(systemPrompt.prefix(1200))
        let latestText = String(latest.content.prefix(3200))
        var remaining = max(0, 6000 - latestText.count - 120)
        var priorLines: [String] = []

        for msg in history.dropLast().reversed() {
            let speaker = msg.role == "user" ? "User" : "Assistant"
            let line = "\(speaker): \(String(msg.content.prefix(1400)))"
            if line.count > remaining { break }
            priorLines.append(line)
            remaining -= (line.count + 2)
        }

        let promptText: String
        if priorLines.isEmpty {
            promptText = latestText
        } else {
            promptText = """
            Recent conversation:
            \(priorLines.reversed().joined(separator: "\n\n"))

            User's latest message:
            \(latestText)
            """
        }

        let session = LanguageModelSession(
            model: .default,
            instructions: Instructions(cleanInstructions)
        )
        let options = GenerationOptions(
            temperature: max(0.0, min(1.0, temperature)),
            maximumResponseTokens: 1400
        )

        var previous = ""
        do {
            let stream = session.streamResponse(to: promptText, options: options)
            for try await snapshot in stream {
                try Task.checkCancellation()
                let current = snapshot.content
                if current.hasPrefix(previous) {
                    let delta = String(current.dropFirst(previous.count))
                    if !delta.isEmpty { await onDelta(delta) }
                } else if !current.isEmpty {
                    let commonCount = zip(previous, current).prefix(while: { $0 == $1 }).count
                    let tail = String(current.dropFirst(commonCount))
                    if !tail.isEmpty { await onDelta(tail) }
                }
                previous = current
            }
        } catch let err as LanguageModelSession.GenerationError {
            switch err {
            case .exceededContextWindowSize:
                throw LambDaIssue.message("This chat is longer than Apple On-Device's built-in memory. Tap New Chat in the top right to start fresh.")
            case .assetsUnavailable:
                throw LambDaIssue.message("Apple On-Device model is still finishing its background download. Try again shortly.")
            case .guardrailViolation, .refusal:
                throw LambDaIssue.message("Apple's built-in on-device safety filter declined this request. Try rephrasing.")
            case .unsupportedLanguageOrLocale:
                throw LambDaIssue.message("This language isn't supported by Apple On-Device yet.")
            default:
                throw LambDaIssue.message("Apple On-Device error: \(err.localizedDescription)")
            }
        } catch {
            if Task.isCancelled { throw error }
            throw LambDaIssue.message("Apple On-Device could not finish: \(error.localizedDescription)")
        }
        #else
        throw LambDaIssue.message("Apple On-Device requires iOS 26+ built with FoundationModels.")
        #endif
    }
}
