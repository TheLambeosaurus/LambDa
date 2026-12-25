import Foundation
import EventKit
import Speech
import AppKit

// MARK: - 1. Local On-Device Apple Calendar & Reminders Tools (EventKit — Opt-In & Approval-Gated!)

enum AppleCalendarRemindersTools {
    static let toolNames: Set<String> = [
        "calendar_list_events", "calendar_create_event",
        "reminders_list", "reminders_add"
    ]

    static let writeToolNames: Set<String> = [
        "calendar_create_event", "reminders_add"
    ]

    static let toolSchemas: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "calendar_list_events",
                "description": "Read upcoming events from the user's local Apple Calendar on this Mac (100% private on-device). Use when the user asks about their schedule, meetings, appointments, or availability.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "days_ahead": ["type": "integer", "description": "How many days ahead to check (1 to 30, default 7)"]
                    ],
                    "required": []
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "calendar_create_event",
                "description": "Schedule a new event in the user's local Apple Calendar (LambDa asks the user to approve before saving).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Event title (e.g. 'Dentist Appointment')"],
                        "start_iso": ["type": "string", "description": "Local start date & time in 'YYYY-MM-DD HH:mm' or ISO-8601 format (e.g. '2026-12-26 14:30')"],
                        "duration_minutes": ["type": "integer", "description": "Duration in minutes (default 60)"],
                        "notes": ["type": "string", "description": "Optional notes or location"]
                    ],
                    "required": ["title", "start_iso"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "reminders_list",
                "description": "List incomplete items from the user's local Apple Reminders on this Mac (100% private on-device).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "list_name": ["type": "string", "description": "Optional specific reminder list name (e.g. 'Groceries')"]
                    ],
                    "required": []
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "reminders_add",
                "description": "Add a new item to the user's local Apple Reminders app (LambDa asks the user to approve before saving).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Reminder item text (e.g. 'Buy milk and avocados')"],
                        "list_name": ["type": "string", "description": "Optional reminder list name (e.g. 'Groceries'); uses default list if omitted"],
                        "due_iso": ["type": "string", "description": "Optional due date/time in 'YYYY-MM-DD HH:mm' or 'YYYY-MM-DD' format"],
                        "notes": ["type": "string", "description": "Optional notes"]
                    ],
                    "required": ["title"]
                ]
            ]
        ]
    ]

    static func parseFlexibleDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let formats = [
            "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd h:mm a", "yyyy-MM-dd", "MM/dd/yyyy HH:mm", "MM/dd/yyyy h:mm a"
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }

    static func listUpcomingEvents(daysAhead: Int = 7) async -> (ok: Bool, output: String, summary: String) {
        let store = EKEventStore()
        let granted: Bool
        do {
            granted = try await store.requestFullAccessToEvents()
        } catch {
            return (false, "Calendar access error: \(error.localizedDescription)", "Calendar permission needed")
        }
        guard granted else {
            return (false, "Calendar access was not granted. Enable Calendar access for LambDa in System Settings → Privacy & Security → Calendars.", "Calendar permission denied")
        }
        let clampedDays = max(1, min(30, daysAhead))
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: clampedDays, to: start) ?? start.addingTimeInterval(Double(clampedDays) * 86400)
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: pred).sorted { $0.startDate < $1.startDate }
        if events.isEmpty {
            return (true, "No Apple Calendar events scheduled for the next \(clampedDays) day(s).", "0 events in next \(clampedDays)d")
        }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        let lines = events.prefix(40).map { ev -> String in
            let when = ev.isAllDay ? "\(DateFormatter.localizedString(from: ev.startDate, dateStyle: .medium, timeStyle: .none)) (All day)" : df.string(from: ev.startDate)
            let loc = (ev.location?.isEmpty == false) ? " @ \(ev.location!)" : ""
            return "- \(when): \(ev.title ?? "Untitled")\(loc) [\(ev.calendar.title)]"
        }
        return (true, "Upcoming Apple Calendar Events (next \(clampedDays)d):\n" + lines.joined(separator: "\n"), "Checked \(events.count) calendar event(s)")
    }

    static func createEvent(title: String, startISO: String, durationMinutes: Int = 60, notes: String? = nil) async -> (ok: Bool, output: String, summary: String) {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToEvents()) == true else {
            return (false, "Calendar access was not granted. Enable Calendar access for LambDa in System Settings → Privacy & Security → Calendars.", "Calendar permission denied")
        }
        guard let start = parseFlexibleDate(startISO) else {
            return (false, "Could not parse date '\(startISO)'. Use format 'YYYY-MM-DD HH:mm' (for example '2026-12-26 14:30').", "Invalid event date")
        }
        let ev = EKEvent(eventStore: store)
        ev.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        ev.startDate = start
        ev.endDate = start.addingTimeInterval(Double(max(15, min(720, durationMinutes))) * 60)
        ev.notes = notes
        ev.calendar = store.defaultCalendarForNewEvents
        do {
            try store.save(ev, span: .thisEvent)
            let when = DateFormatter.localizedString(from: start, dateStyle: .medium, timeStyle: .short)
            return (true, "Added '\(ev.title ?? title)' to Apple Calendar on \(when).", "Added event \"\(title.prefix(32))\"")
        } catch {
            return (false, "Failed to save calendar event: \(error.localizedDescription)", "Calendar save failed")
        }
    }

    static func listReminders(listName: String? = nil) async -> (ok: Bool, output: String, summary: String) {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true else {
            return (false, "Reminders access was not granted. Enable Reminders access for LambDa in System Settings → Privacy & Security → Reminders.", "Reminders permission denied")
        }
        let calendars: [EKCalendar]?
        if let listName, !listName.trimmingCharacters(in: .whitespaces).isEmpty {
            let matched = store.calendars(for: .reminder).filter { $0.title.localizedCaseInsensitiveContains(listName) }
            calendars = matched.isEmpty ? nil : matched
        } else {
            calendars = nil
        }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        let items: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { list in
                cont.resume(returning: list ?? [])
            }
        }
        if items.isEmpty {
            return (true, "No open reminders found.", "0 open reminders")
        }
        let lines = items.prefix(40).map { r -> String in
            let due = r.dueDateComponents?.date.map { " (due \(DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short)))" } ?? ""
            return "- [ ] \(r.title ?? "Untitled")\(due) [\(r.calendar.title)]"
        }
        return (true, "Incomplete Apple Reminders (\(items.count)):\n" + lines.joined(separator: "\n"), "Found \(items.count) reminder(s)")
    }

    static func addReminder(title: String, listName: String? = nil, dueISO: String? = nil, notes: String? = nil) async -> (ok: Bool, output: String, summary: String) {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true else {
            return (false, "Reminders access was not granted. Enable Reminders access for LambDa in System Settings → Privacy & Security → Reminders.", "Reminders permission denied")
        }
        let rem = EKReminder(eventStore: store)
        rem.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        rem.notes = notes
        if let listName, !listName.trimmingCharacters(in: .whitespaces).isEmpty,
           let matched = store.calendars(for: .reminder).first(where: { $0.title.localizedCaseInsensitiveContains(listName) }) {
            rem.calendar = matched
        } else {
            rem.calendar = store.defaultCalendarForNewReminders()
        }
        if let dueISO, let dueDate = parseFlexibleDate(dueISO) {
            rem.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
        }
        do {
            try store.save(rem, commit: true)
            let listLabel = rem.calendar?.title ?? "Reminders"
            return (true, "Added reminder '\(rem.title ?? title)' to list '\(listLabel)'.", "Added reminder \"\(title.prefix(32))\"")
        } catch {
            return (false, "Failed to save reminder: \(error.localizedDescription)", "Reminder save failed")
        }
    }
}

// MARK: - 2. 100% On-Device Voice Memo & Audio Transcription (SFSpeechURLRecognitionRequest)

enum AudioMemoTranscriber {
    static let supportedExtensions: Set<String> = ["m4a", "mp3", "wav", "aiff", "aif", "caf", "aac"]

    static func isAudioFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    static func transcribe(url: URL) async -> Result<String, ChatIssue> {
        let auth: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard auth == .authorized else {
            return .failure(.message("Enable Speech Recognition for LambDa in System Settings → Privacy & Security to transcribe audio files privately on your Mac."))
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable else {
            return .failure(.message("On-device Speech recognizer is currently unavailable."))
        }

        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }

        return await withCheckedContinuation { cont in
            var resumed = false
            recognizer.recognitionTask(with: req) { result, error in
                guard !resumed else { return }
                if let error {
                    resumed = true
                    cont.resume(returning: .failure(.message("Audio transcription failed: \(error.localizedDescription)")))
                } else if let result, result.isFinal {
                    resumed = true
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        cont.resume(returning: .failure(.message("No speech detected in \(url.lastPathComponent).")))
                    } else {
                        cont.resume(returning: .success(text))
                    }
                }
            }
        }
    }
}

// MARK: - 3. 1-Click Interactive Mac Screen Area Snip (screencapture -i)

enum ScreenSnipHelper {
    static func captureInteractiveRegionPNG() async -> Data? {
        await Task.detached(priority: .userInitiated) {
            let tmp = FileManager.default.temporaryDirectory.appending(path: "lambda-snip-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-i", "-x", tmp.path]
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: tmp.path) else { return nil }
                return try? Data(contentsOf: tmp)
            } catch {
                return nil
            }
        }.value
    }
}

// MARK: - 4. Apple Mail Draft Handoff & Ollama RAM Unloader

@MainActor
enum AppleMailHandoff {
    static func openDraftInMail(subject: String, bodyMarkdown: String) {
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Draft from LambDa" : subject
        let plainBody = bodyMarkdown
            .replacingOccurrences(of: "```[\\s\\S]*?```", with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let mailSvc = NSSharingService(named: .composeEmail) {
            mailSvc.subject = cleanSubject
            if mailSvc.canPerform(withItems: [plainBody]) {
                mailSvc.perform(withItems: [plainBody])
                return
            }
        }
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.queryItems = [
            URLQueryItem(name: "subject", value: cleanSubject),
            URLQueryItem(name: "body", value: String(plainBody.prefix(4000)))
        ]
        if let url = comps.url {
            NSWorkspace.shared.open(url)
        }
    }
}

enum OllamaRAMHelper {
    static func unloadModels(_ names: [String], baseURL: String) async -> Int {
        guard let url = try? OllamaClient.endpoint("/api/generate", baseURL: baseURL) else { return 0 }
        let conf = URLSessionConfiguration.ephemeral
        conf.connectionProxyDictionary = [:]
        let session = URLSession(configuration: conf)
        defer { session.invalidateAndCancel() }
        var unloaded = 0
        for name in names {
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": name, "keep_alive": 0])
            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                unloaded += 1
            }
        }
        return unloaded
    }
}
