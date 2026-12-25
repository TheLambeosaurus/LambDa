import Foundation
import SwiftUI
import AppKit

// MARK: - 1. Parallel Sub-Agents Orchestrator (Fan-Out Research, Code Analysis & Synthesis)

struct SubAgentTaskInput: Sendable {
    var role: String
    var prompt: String
    var useWeb: Bool
}

enum SubAgentOrchestrator {
    static let toolName = "delegate_subtasks"

    static let toolSchema: [String: Any] = [
        "type": "function",
        "function": [
            "name": toolName,
            "description": "Fan out 2 to 4 independent focused subtasks to specialized LambDa sub-agents and gather their concise findings so you can synthesize one clear answer. Great for comparing multiple products/options, running parallel web research across angles, or auditing multiple aspects of code simultaneously.",
            "parameters": [
                "type": "object",
                "properties": [
                    "tasks": [
                        "type": "array",
                        "description": "2 to 4 distinct subtasks to run.",
                        "items": [
                            "type": "object",
                            "properties": [
                                "role": ["type": "string", "description": "Short specialist role (e.g. 'Pricing Researcher', 'Swift Concurrency Auditor', 'Pros & Cons Analyst')"],
                                "prompt": ["type": "string", "description": "Clear, self-contained question or analysis assignment for this sub-agent."],
                                "use_web": ["type": "boolean", "description": "Set true if this sub-agent should run live public web search before answering."]
                            ],
                            "required": ["role", "prompt"]
                        ]
                    ]
                ],
                "required": ["tasks"]
            ]
        ]
    ]

    static func parseTasks(from arguments: [String: Any]) -> [SubAgentTaskInput] {
        guard let rawTasks = arguments["tasks"] as? [[String: Any]] else { return [] }
        var out: [SubAgentTaskInput] = []
        for item in rawTasks.prefix(4) {
            let role = ((item["role"] as? String) ?? "Specialist \(out.count + 1)")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = ((item["prompt"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let useWeb = (item["use_web"] as? Bool) ?? false
            guard !prompt.isEmpty else { continue }
            out.append(SubAgentTaskInput(
                role: role.isEmpty ? "Specialist \(out.count + 1)" : String(role.prefix(48)),
                prompt: String(prompt.prefix(2400)),
                useWeb: useWeb
            ))
        }
        return out
    }

    /// Executes 1–4 sub-agent tasks:
    /// - All `useWeb` web lookups run truly in parallel via `withTaskGroup`.
    /// - Cloud provider LLM turns run truly in parallel via `withTaskGroup`.
    /// - Local Ollama LLM turns run cleanly back-to-back on the shared GPU/unified RAM so Ollama never thrashes KV cache or OOMs.
    static func runSubtasks(
        tasks: [SubAgentTaskInput],
        allowWeb: Bool,
        useAppleOnDevice: Bool,
        cloudSel: (provider: CloudProviderID, modelID: String)?,
        cloudAPIKey: String,
        localBaseURL: String,
        localModel: String,
        localSupportsThinking: Bool,
        localNumCtx: Int,
        displayModelName: String,
        onProgress: @MainActor @Sendable ([SubAgentRunRecord]) -> Void
    ) async -> (records: [SubAgentRunRecord], combinedReport: String) {
        guard !tasks.isEmpty else {
            return ([], "No valid subtasks were provided to `delegate_subtasks`.")
        }

        var records = tasks.enumerated().map { idx, t in
            SubAgentRunRecord(
                id: "sub-\(idx)-\(UUID().uuidString.prefix(6))",
                role: t.role,
                prompt: t.prompt,
                status: .pending,
                output: "",
                modelName: displayModelName,
                durationSeconds: nil,
                usedWeb: t.useWeb && allowWeb
            )
        }
        await onProgress(records)

        // Phase 1: Fan out all live web research truly concurrently!
        var webContexts: [Int: String] = [:]
        if allowWeb && tasks.contains(where: \.useWeb) {
            for i in records.indices where tasks[i].useWeb {
                records[i].status = .running
            }
            await onProgress(records)

            await withTaskGroup(of: (Int, String).self) { group in
                for (i, t) in tasks.enumerated() where t.useWeb {
                    group.addTask {
                        let q = String(t.prompt.prefix(240))
                        if let pages = try? await WebResearch.query(q, limit: 3600), !pages.isEmpty {
                            let joined = pages.prefix(3).enumerated().map { idx, p in
                                "[\(idx + 1)] \(p.source.title) (\(p.source.url.absoluteString))\n\(String(p.text.prefix(1100)))"
                            }.joined(separator: "\n\n")
                            return (i, joined)
                        }
                        return (i, "")
                    }
                }
                for await (idx, ctx) in group {
                    if !ctx.isEmpty { webContexts[idx] = ctx }
                }
            }
        }

        // Helper to execute a single specialist sub-agent turn
        @Sendable func executeOne(index: Int, task: SubAgentTaskInput, webContext: String?) async -> (index: Int, ok: Bool, output: String, duration: Double) {
            let t0 = Date()
            var userBody = task.prompt
            if let webContext, !webContext.isEmpty {
                userBody += "\n\n[Live web research gathered for your subtask — cite links inline:]\n\(webContext)"
            }
            let msgs: [[String: Any]] = [
                ["role": "system", "content": "You are LambDa Sub-Agent acting as '\(task.role)'. Deliver a crisp, factual, well-structured brief (4-8 concise bullets or a compact table) focused strictly on your assigned subtask. Do not add filler."],
                ["role": "user", "content": userBody]
            ]
            do {
                let res: TurnResult
                if useAppleOnDevice {
                    res = try await AppleOnDeviceEngine.streamTurn(messages: msgs, maxTokens: 700, temperature: 0.25, onContent: { _ in })
                } else if let cloudSel {
                    res = try await CloudClient.streamTurn(
                        provider: cloudSel.provider,
                        modelID: cloudSel.modelID,
                        apiKey: cloudAPIKey,
                        messages: msgs,
                        tools: nil,
                        maxTokens: 1100,
                        temperature: 0.25,
                        onThinking: { _ in },
                        onContent: { _ in }
                    )
                } else {
                    res = try await StreamEngine.streamTurn(
                        baseURL: localBaseURL,
                        model: localModel,
                        messages: msgs,
                        tools: nil,
                        supportsThinking: localSupportsThinking,
                        reason: false,
                        numCtx: min(localNumCtx, 8192),
                        numPredict: StreamEngine.modelAlwaysOpensThinkTag(localModel) ? 3072 : 1200,
                        temperature: 0.25,
                        initialTimeoutSeconds: 180,
                        interTokenTimeoutSeconds: 45,
                        onThinking: { _ in },
                        onContent: { _ in }
                    )
                }
                let rawContent = res.content.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = !rawContent.isEmpty
                    ? rawContent
                    : (res.thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                       ? ""
                       : String(res.thinking.trimmingCharacters(in: .whitespacesAndNewlines).suffix(1200)))
                let elapsed = Date().timeIntervalSince(t0)
                return (index, !text.isEmpty, text.isEmpty ? "(Sub-agent returned empty output)" : text, elapsed)
            } catch {
                return (index, false, "Sub-agent error: \(error.localizedDescription)", Date().timeIntervalSince(t0))
            }
        }

        // Phase 2: Execute Cloud sub-agents in true parallel; run Local Ollama sub-agents cleanly without VRAM thrash
        if cloudSel != nil {
            for i in records.indices { records[i].status = .running }
            await onProgress(records)

            await withTaskGroup(of: (Int, Bool, String, Double).self) { group in
                for (i, t) in tasks.enumerated() {
                    let ctx = webContexts[i]
                    group.addTask {
                        let r = await executeOne(index: i, task: t, webContext: ctx)
                        return (r.index, r.ok, r.output, r.duration)
                    }
                }
                for await (idx, ok, out, dur) in group {
                    records[idx].status = ok ? .completed : .failed
                    records[idx].output = out
                    records[idx].durationSeconds = dur
                    await onProgress(records)
                }
            }
        } else {
            for (i, t) in tasks.enumerated() {
                if Task.isCancelled { break }
                records[i].status = .running
                await onProgress(records)
                let r = await executeOne(index: i, task: t, webContext: webContexts[i])
                records[i].status = r.ok ? .completed : .failed
                records[i].output = r.output
                records[i].durationSeconds = r.duration
                await onProgress(records)
            }
        }

        let report = records.enumerated().map { idx, rec in
            let state = rec.status == .completed ? "COMPLETED" : "FAILED"
            let durStr = rec.durationSeconds.map { String(format: " (%.1fs)", $0) } ?? ""
            return "### Sub-Agent \(idx + 1): \(rec.role) [\(state)\(durStr)]\n\(rec.output)"
        }.joined(separator: "\n\n")

        return (records, "All \(records.count) sub-agents finished. Synthesize their findings into one clear, unified final answer for the user:\n\n\(report)")
    }
}

// MARK: - 2. Live & Saved Parallel Sub-Agents Progress Card

struct SubAgentsProgressCard: View {
    let runs: [SubAgentRunRecord]
    @State private var expandedCard = true
    @State private var expandedWorkerIDs: Set<String> = []

    var body: some View {
        let doneCount = runs.filter { $0.status == .completed }.count
        let activeCount = runs.filter { $0.status == .running }.count

        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.14)) { expandedCard.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expandedCard ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Image(systemName: "person.3.sequence.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.purple)
                    Text(activeCount > 0
                         ? "Parallel Sub-Agents (\(doneCount)/\(runs.count) done · \(activeCount) active)"
                         : "Parallel Sub-Agents (\(doneCount)/\(runs.count) completed)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expandedCard {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(runs) { rec in
                        let isExpanded = expandedWorkerIDs.contains(rec.id)
                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.12)) {
                                    if isExpanded { expandedWorkerIDs.remove(rec.id) }
                                    else { expandedWorkerIDs.insert(rec.id) }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    switch rec.status {
                                    case .pending:
                                        Image(systemName: "clock")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    case .running:
                                        CalmSpinner(size: 10.5)
                                    case .completed:
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.green)
                                    case .failed:
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.red)
                                    }

                                    Text(rec.role)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    if rec.usedWeb {
                                        Text("Web")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.blue.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.blue)
                                    }

                                    Spacer()

                                    if let dur = rec.durationSeconds {
                                        Text(String(format: "%.1fs", dur))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                    if !rec.output.isEmpty {
                                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExpanded && !rec.output.isEmpty {
                                Text(verbatim: rec.output)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(2.5)
                                    .textSelection(.enabled)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(CodexTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(CodexTheme.border, lineWidth: 1))
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.purple.opacity(0.24), lineWidth: 1))
    }
}

// MARK: - 3. Real Local Model Speed Benchmarker & Persistent Benchmark Store

enum ModelBenchmarkStore {
    static var benchmarksURL: URL { dataFolder.appending(path: "benchmarks.json") }

    static func load() -> [String: ModelBenchmarkRecord] {
        guard let data = try? Data(contentsOf: benchmarksURL),
              let list = try? JSONDecoder().decode([ModelBenchmarkRecord].self, from: data) else {
            return [:]
        }
        var map: [String: ModelBenchmarkRecord] = [:]
        for item in list { map[item.modelID] = item }
        return map
    }

    static func save(_ map: [String: ModelBenchmarkRecord]) {
        let list = map.values.sorted { $0.tokensPerSecond > $1.tokensPerSecond }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: benchmarksURL, options: .atomic)
        }
    }
}

enum ModelBenchmarker {
    /// Streams a deterministic ~55-token prompt to measure true Time-to-First-Token (ms) and decode speed (tok/s) on the user's exact Mac hardware.
    static func benchmarkOllamaModel(model: String, baseURL: String) async throws -> ModelBenchmarkRecord {
        let url = try OllamaClient.endpoint("/api/chat", baseURL: baseURL)
        var req = URLRequest(url: url, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": model,
            "stream": true,
            "think": false,
            "keep_alive": "60s",
            "options": [
                "num_ctx": 2048,
                "num_predict": 72,
                "temperature": 0.1
            ],
            "messages": [
                ["role": "user", "content": "Give 4 crisp one-sentence tips for staying organized at work. Plain numbered list only."]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let conf = URLSessionConfiguration.ephemeral
        conf.connectionProxyDictionary = [:]
        let session = URLSession(configuration: conf)
        defer { session.invalidateAndCancel() }

        let startAt = Date()
        let (bytes, resp) = try await session.bytes(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ChatIssue.message("Benchmark failed for \(model) (HTTP \(http.statusCode)).")
        }

        var firstTokenAt: Date? = nil
        var textChars = 0
        var evalCount = 0
        var evalDurationNS: Int64 = 0

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard !line.isEmpty,
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let msg = obj["message"] as? [String: Any] {
                let c = (msg["content"] as? String) ?? ""
                let t = (msg["thinking"] as? String) ?? ""
                if (!c.isEmpty || !t.isEmpty) && firstTokenAt == nil {
                    firstTokenAt = Date()
                }
                textChars += c.count + t.count
            }
            if (obj["done"] as? Bool) == true {
                evalCount = (obj["eval_count"] as? Int) ?? max(1, textChars / 4)
                if let ed = obj["eval_duration"] as? Int64 { evalDurationNS = ed }
                else if let num = obj["eval_duration"] as? NSNumber { evalDurationNS = num.int64Value }
                break
            }
        }

        let endAt = Date()
        let ttftMs = Int(((firstTokenAt ?? endAt).timeIntervalSince(startAt)) * 1000.0)
        let tps: Double
        if evalCount > 0 && evalDurationNS > 0 {
            tps = Double(evalCount) / (Double(evalDurationNS) / 1_000_000_000.0)
        } else {
            let genSec = max(0.05, endAt.timeIntervalSince(firstTokenAt ?? startAt))
            tps = Double(max(1, textChars / 4)) / genSec
        }

        return ModelBenchmarkRecord(
            modelID: model,
            ttftMs: max(1, ttftMs),
            tokensPerSecond: (tps * 10).rounded() / 10.0,
            outputTokens: max(1, evalCount),
            measuredAt: Date()
        )
    }
}

// MARK: - 4. macOS System Services Provider & `lambda://` Deep Link Handler

@MainActor
final class LambDaServicesProvider: NSObject {
    static let shared = LambDaServicesProvider()

    @objc func askLambDaFromService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        var handled = false

        // 1. Check shared file URLs first (Finder / Preview / Mail attachments)
        if let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            Desk.shared.start()
            for url in urls.prefix(5) {
                Desk.shared.handleDroppedOrPickedURL(url)
            }
            if Desk.shared.prompt.isEmpty {
                Desk.shared.prompt = urls.count == 1
                    ? "Help me understand or work with \(urls[0].lastPathComponent)."
                    : "Help me analyze these \(urls.count) files."
            }
            handled = true
        }

        // 2. Check selected plain text or web URL from any Mac app
        if !handled, let text = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            Desk.shared.start()
            if text.hasPrefix("http://") || text.hasPrefix("https://"), !text.contains("\n"), text.count < 1000 {
                Desk.shared.prompt = "Summarize or help with this link:\n\(text)"
            } else {
                Desk.shared.prompt = "Help me with this selected text:\n\n\(String(text.prefix(6000)))"
            }
            handled = true
        }

        if !handled {
            error.pointee = "Select text or a file before sending to LambDa."
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard let payload = LambDaDeepLinkParser.parse(url) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let desk = Desk.shared
        if !desk.running {
            desk.start()
            if let fp = payload.filePath, FileManager.default.fileExists(atPath: fp) {
                desk.handleDroppedOrPickedURL(URL(fileURLWithPath: fp))
            }
            desk.prompt = payload.prompt
            if payload.autoSend && !desk.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                desk.send()
            }
        }
    }
}

// MARK: - 5. Desk Extensions for Benchmarks, Auto-Idle RAM Reclaim & Parallel Sub-Agents

extension Desk {
    func benchmarkSingleModel(_ modelName: String) {
        guard !benchmarkingModels, !anyThreadRunning, ollamaOnline else { return }
        benchmarkingModels = true
        benchmarkStatus = "Benchmarking \(displayName(forModelID: modelName))…"
        let baseURL = settings.ollamaBaseURL
        benchmarkTask = Task {
            defer {
                benchmarkingModels = false
                benchmarkStatus = ""
                benchmarkTask = nil
                lastLocalModelTurnEndedAt = Date()
            }
            do {
                let rec = try await ModelBenchmarker.benchmarkOllamaModel(model: modelName, baseURL: baseURL)
                modelBenchmarks[modelName] = rec
                ModelBenchmarkStore.save(modelBenchmarks)
                runningModels = await OllamaClient.listRunning(baseURL: baseURL)
            } catch {
                if !Task.isCancelled {
                    problem = "Benchmark failed for \(modelName): \(error.localizedDescription)"
                }
            }
        }
    }

    func benchmarkAllInstalledModels() {
        guard !benchmarkingModels, !anyThreadRunning, ollamaOnline, !installedModels.isEmpty else { return }
        benchmarkingModels = true
        let targets = installedModels.map(\.name)
        let baseURL = settings.ollamaBaseURL
        benchmarkTask = Task {
            defer {
                benchmarkingModels = false
                benchmarkStatus = ""
                benchmarkTask = nil
                lastLocalModelTurnEndedAt = Date()
            }
            for (idx, name) in targets.enumerated() {
                if Task.isCancelled { break }
                benchmarkStatus = "Benchmarking \(idx + 1)/\(targets.count): \(displayName(forModelID: name))…"
                if let rec = try? await ModelBenchmarker.benchmarkOllamaModel(model: name, baseURL: baseURL) {
                    modelBenchmarks[name] = rec
                    ModelBenchmarkStore.save(modelBenchmarks)
                }
            }
            runningModels = await OllamaClient.listRunning(baseURL: baseURL)
        }
    }

    func cancelBenchmark() {
        benchmarkTask?.cancel()
        benchmarkTask = nil
        benchmarkingModels = false
        benchmarkStatus = ""
    }

    /// Evaluates whether idle local Ollama models have sat unused beyond `settings.idleUnloadMinutes` and should be unloaded to free unified RAM.
    func shouldAutoUnloadIdleModels(now: Date = Date()) -> Bool {
        guard settings.idleUnloadMinutes > 0 else { return false }
        guard ollamaOnline, !anyThreadRunning, !benchmarkingModels, !compareRunning else { return false }
        guard !runningModels.isEmpty else { return false }
        guard let lastEnded = lastLocalModelTurnEndedAt else { return false }
        return now.timeIntervalSince(lastEnded) >= Double(settings.idleUnloadMinutes * 60)
    }

    func checkIdleRAMReclaim() async {
        guard shouldAutoUnloadIdleModels() else { return }
        let names = runningModels.map(\.name)
        guard !names.isEmpty else { return }
        let count = await OllamaRAMHelper.unloadModels(names, baseURL: settings.ollamaBaseURL)
        runningModels = await OllamaClient.listRunning(baseURL: settings.ollamaBaseURL)
        if count > 0 {
            lastLocalModelTurnEndedAt = nil
            AppLogger.shared.info("ram", "Auto-unloaded \(count) idle Ollama model(s) after \(settings.idleUnloadMinutes)m inactivity")
            ramStatusNotice = "Auto-freed RAM (\(count) idle model\(count == 1 ? "" : "s") unloaded)"
            try? await Task.sleep(for: .seconds(4))
            ramStatusNotice = ""
        }
    }
}
