import Foundation
import AppIntents
import EventKit
import Speech

// MARK: - 1. Siri & iPhone Action Button AppIntents ("Hey Siri, Ask LambDa…")

@MainActor
final class LambDaDeepLinkBridge {
    static let shared = LambDaDeepLinkBridge()
    var onPromptReceived: ((String, Bool) -> Void)?
    private var queuedPrompt: (text: String, autoSend: Bool)?

    func deliver(prompt: String, autoSend: Bool = true) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let handler = onPromptReceived {
            handler(trimmed, autoSend)
        } else {
            queuedPrompt = (trimmed, autoSend)
        }
    }

    func flushQueued() {
        guard let q = queuedPrompt, let handler = onPromptReceived else { return }
        queuedPrompt = nil
        handler(q.text, q.autoSend)
    }
}

struct AskLambDaIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask LambDa"
    static var description = IntentDescription("Ask LambDa a question or start a helpful conversation on your iPhone.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Question")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult {
        LambDaDeepLinkBridge.shared.deliver(prompt: question, autoSend: true)
        return .result()
    }
}

struct DrawWithLambDaIntent: AppIntent {
    static var title: LocalizedStringResource = "Draw a Picture with LambDa"
    static var description = IntentDescription("Ask LambDa to draw a picture directly in chat.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "What to draw")
    var subject: String

    @MainActor
    func perform() async throws -> some IntentResult {
        LambDaDeepLinkBridge.shared.deliver(prompt: "Draw \(subject)", autoSend: true)
        return .result()
    }
}

struct LambDaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskLambDaIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Open \(.applicationName) to ask a question"
            ],
            shortTitle: "Ask LambDa",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: DrawWithLambDaIntent(),
            phrases: [
                "Draw with \(.applicationName)"
            ],
            shortTitle: "Draw with LambDa",
            systemImageName: "paintbrush.pointed.fill"
        )
    }
}

// MARK: - 2. iPhone On-Device Calendar & Reminders Quick Helper (EventKit)

enum IOSEventKitHelper {
    /// Detects everyday calendar/reminder requests on iPhone and fetches local schedule context or adds a reminder cleanly.
    static func handleLocalScheduleHelper(for prompt: String) async -> (directReply: String?, contextBlock: String?) {
        let lower = prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        // Check upcoming calendar schedule
        if lower.contains("my calendar") || lower.contains("my schedule") || lower.contains("on my calendar") || lower.contains("events tomorrow") || lower.contains("events today") {
            let store = EKEventStore()
            guard (try? await store.requestFullAccessToEvents()) == true else {
                return (nil, "[Local Apple Calendar access is not enabled yet. The user can allow Calendar access in iPhone Settings → LambDa.]")
            }
            let start = Calendar.current.startOfDay(for: Date())
            let end = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86400)
            let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let events = store.events(matching: pred).sorted { $0.startDate < $1.startDate }
            if events.isEmpty {
                return (nil, "[Local Apple Calendar (next 7 days): No scheduled events found.]")
            }
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            let lines = events.prefix(25).map { ev in
                let when = ev.isAllDay ? DateFormatter.localizedString(from: ev.startDate, dateStyle: .medium, timeStyle: .none) + " (All day)" : df.string(from: ev.startDate)
                return "- \(when): \(ev.title ?? "Untitled")"
            }
            return (nil, "[Local Apple Calendar events on this iPhone (next 7 days):\n\(lines.joined(separator: "\n"))]")
        }

        // Check open reminders
        if lower.contains("my reminders") || lower.contains("my to-do") || lower.contains("my grocery list") || lower.contains("shopping list") && lower.contains("what") {
            let store = EKEventStore()
            guard (try? await store.requestFullAccessToReminders()) == true else { return (nil, nil) }
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            let items: [EKReminder] = await withCheckedContinuation { cont in
                store.fetchReminders(matching: pred) { cont.resume(returning: $0 ?? []) }
            }
            let lines = items.prefix(25).map { "- [ ] \($0.title ?? "Untitled") [\($0.calendar.title)]" }
            return (nil, "[Open Apple Reminders on this iPhone:\n\(lines.isEmpty ? "None" : lines.joined(separator: "\n"))]")
        }

        // Direct "remind me to <task>" quick save
        for prefix in ["remind me to ", "add reminder ", "add to my reminders: ", "add to reminders: "] {
            if lower.hasPrefix(prefix) {
                let itemTitle = String(prompt.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !itemTitle.isEmpty else { break }
                let store = EKEventStore()
                guard (try? await store.requestFullAccessToReminders()) == true else {
                    return ("Please allow Reminders access for LambDa in iPhone Settings so I can save reminders for you.", nil)
                }
                let rem = EKReminder(eventStore: store)
                rem.title = itemTitle
                rem.calendar = store.defaultCalendarForNewReminders()
                do {
                    try store.save(rem, commit: true)
                    return ("Done! I added **\(itemTitle)** to your Apple Reminders (\(rem.calendar?.title ?? "Reminders")).", nil)
                } catch {
                    return ("Couldn't save that reminder: \(error.localizedDescription)", nil)
                }
            }
        }
        return (nil, nil)
    }
}

// MARK: - 3. iPhone 100% On-Device Voice Memo / Audio File Transcriber

enum IOSAudioTranscriber {
    static let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "caf", "aac", "aiff"]

    static func isAudioFile(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    static func transcribe(url: URL) async -> Result<String, LambDaIssue> {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let auth: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard auth == .authorized else {
            return .failure(.message("Allow Speech Recognition in iPhone Settings to transcribe voice memos privately."))
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable else {
            return .failure(.message("On-device Speech recognizer is temporarily unavailable."))
        }

        // Copy to temp so security-scoped URL stays accessible across async speech task
        let tmp = FileManager.default.temporaryDirectory.appending(path: "lambda-audio-\(UUID().uuidString).\(url.pathExtension)")
        do {
            try FileManager.default.copyItem(at: url, to: tmp)
        } catch {
            return .failure(.message("Could not read audio file: \(error.localizedDescription)"))
        }

        let req = SFSpeechURLRecognitionRequest(url: tmp)
        req.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }

        let res: Result<String, LambDaIssue> = await withCheckedContinuation { cont in
            var done = false
            recognizer.recognitionTask(with: req) { result, error in
                guard !done else { return }
                if let error {
                    done = true
                    cont.resume(returning: .failure(.message(error.localizedDescription)))
                } else if let result, result.isFinal {
                    done = true
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(returning: text.isEmpty ? .failure(.message("No speech detected in recording.")) : .success(text))
                }
            }
        }
        try? FileManager.default.removeItem(at: tmp)
        return res
    }
}
