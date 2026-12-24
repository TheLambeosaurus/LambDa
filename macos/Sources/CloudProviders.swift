import Foundation

// MARK: - Privacy Tier Classification (Honest, Family-Friendly Guardrails)

enum PrivacyTier: String, Codable, Equatable, Sendable {
    case privateOnDevice
    case cloudNoTraining
    case cloudMayLog

    var isPrivate: Bool { self == .privateOnDevice }

    var shortLabel: String {
        switch self {
        case .privateOnDevice: return "Private · On-Device"
        case .cloudNoTraining: return "Free Cloud · No Training"
        case .cloudMayLog: return "Free Cloud · May Log"
        }
    }

    var compactBadge: String {
        switch self {
        case .privateOnDevice: return "Private"
        case .cloudNoTraining: return "No Train"
        case .cloudMayLog: return "May Log"
        }
    }

    var systemIcon: String {
        switch self {
        case .privateOnDevice: return "lock.shield.fill"
        case .cloudNoTraining: return "cloud.fill"
        case .cloudMayLog: return "exclamationmark.icloud.fill"
        }
    }

    var explanation: String {
        switch self {
        case .privateOnDevice:
            return "Runs 100% locally on your Mac — nothing leaves your device or is stored on any server."
        case .cloudNoTraining:
            return "Prompts are sent to the provider's cloud servers (API no-training policy). Switch to Private · On-Device for sensitive personal, medical, or financial info."
        case .cloudMayLog:
            return "Free cloud tiers may log or use prompts to improve models. Switch to Private · On-Device before sharing medical, financial, passwords, or private personal info."
        }
    }
}

// MARK: - Free Online AI Providers & Model Definitions

enum CloudProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini
    case openrouter
    case groq
    case github
    case cerebras
    case mistral

    var id: String { rawValue }

    var privacyTier: PrivacyTier {
        switch self {
        case .groq, .cerebras:
            return .cloudNoTraining
        case .gemini, .openrouter, .github, .mistral:
            return .cloudMayLog
        }
    }

    var privacyNote: String {
        switch self {
        case .gemini:
            return "Google AI Studio free tier may log & train on prompts to improve products."
        case .openrouter:
            return "OpenRouter :free routes require prompt-logging consent with upstream providers."
        case .groq:
            return "Groq API policy: no training on API prompts (still processed on cloud servers)."
        case .github:
            return "GitHub Models free tier may retain telemetry/prompts under GitHub's preview terms."
        case .cerebras:
            return "Cerebras API policy: no training on API prompts (still processed on cloud servers)."
        case .mistral:
            return "Mistral Experiment free tier allows Mistral to train on prompts."
        }
    }

    var displayName: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openrouter: return "OpenRouter Free"
        case .groq: return "Groq"
        case .github: return "GitHub Models"
        case .cerebras: return "Cerebras"
        case .mistral: return "Mistral Free"
        }
    }

    var shortName: String {
        switch self {
        case .gemini: return "Gemini"
        case .openrouter: return "OpenRouter"
        case .groq: return "Groq"
        case .github: return "GitHub"
        case .cerebras: return "Cerebras"
        case .mistral: return "Mistral"
        }
    }

    var tagline: String {
        switch self {
        case .gemini: return "Free AI Studio tier · 1M context, coding, vision & thinking"
        case .openrouter: return "100% free (:free) router — auto-discovers live free frontier models"
        case .groq: return "Free ultra-fast LPU inference for Llama 3.3 70B, Qwen 3 & GPT-OSS"
        case .github: return "Free with any GitHub account — GPT-4.1, DeepSeek R1 & Codestral"
        case .cerebras: return "Free 1,000+ tok/s wafer-scale speed for Qwen 3 Coder & Llama"
        case .mistral: return "Free Experiment tier — Devstral & Codestral coding specialists"
        }
    }

    var chatEndpoint: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        case .openrouter: return "https://openrouter.ai/api/v1/chat/completions"
        case .groq: return "https://api.groq.com/openai/v1/chat/completions"
        case .github: return "https://models.github.ai/inference/chat/completions"
        case .cerebras: return "https://api.cerebras.ai/v1/chat/completions"
        case .mistral: return "https://api.mistral.ai/v1/chat/completions"
        }
    }

    var keyPageURL: URL {
        switch self {
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")!
        case .openrouter: return URL(string: "https://openrouter.ai/keys")!
        case .groq: return URL(string: "https://console.groq.com/keys")!
        case .github: return URL(string: "https://github.com/settings/tokens")!
        case .cerebras: return URL(string: "https://cloud.cerebras.ai/")!
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys")!
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .gemini: return "AIza…"
        case .openrouter: return "sk-or-v1-…"
        case .groq: return "gsk_…"
        case .github: return "github_pat_… (needs models:read)"
        case .cerebras: return "csk-…"
        case .mistral: return "Mistral API key…"
        }
    }

    var defaultModels: [CloudModel] {
        switch self {
        case .gemini:
            return [
                CloudModel(provider: .gemini, modelID: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash", contextLength: 1_048_576, supportsTools: true, supportsThinking: true, supportsVision: true),
                CloudModel(provider: .gemini, modelID: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro", contextLength: 1_048_576, supportsTools: true, supportsThinking: true, supportsVision: true),
                CloudModel(provider: .gemini, modelID: "gemini-2.5-flash-lite", displayName: "Gemini 2.5 Flash-Lite", contextLength: 1_048_576, supportsTools: true, supportsThinking: false, supportsVision: true)
            ]
        case .openrouter:
            return [
                CloudModel(provider: .openrouter, modelID: "openrouter/free", displayName: "OpenRouter Free Auto", contextLength: 200_000, supportsTools: true, supportsThinking: true, supportsVision: false),
                CloudModel(provider: .openrouter, modelID: "google/gemma-4-31b-it:free", displayName: "Gemma 4 31B (Free)", contextLength: 262_144, supportsTools: true, supportsThinking: true, supportsVision: true),
                CloudModel(provider: .openrouter, modelID: "nvidia/nemotron-3-ultra-550b-a55b:free", displayName: "Nemotron 3 Ultra 550B (Free)", contextLength: 1_000_000, supportsTools: true, supportsThinking: true, supportsVision: false),
                CloudModel(provider: .openrouter, modelID: "z-ai/glm-5.3:free", displayName: "GLM 5.3 (Free)", contextLength: 1_048_576, supportsTools: true, supportsThinking: true, supportsVision: false)
            ]
        case .groq:
            return [
                CloudModel(provider: .groq, modelID: "llama-3.3-70b-versatile", displayName: "Llama 3.3 70B", contextLength: 131_072, supportsTools: true, supportsThinking: false, supportsVision: false),
                CloudModel(provider: .groq, modelID: "qwen/qwen3-32b", displayName: "Qwen 3 32B", contextLength: 131_072, supportsTools: true, supportsThinking: true, supportsVision: false),
                CloudModel(provider: .groq, modelID: "openai/gpt-oss-120b", displayName: "GPT-OSS 120B", contextLength: 131_072, supportsTools: true, supportsThinking: true, supportsVision: false),
                CloudModel(provider: .groq, modelID: "llama-3.1-8b-instant", displayName: "Llama 3.1 8B Instant", contextLength: 131_072, supportsTools: true, supportsThinking: false, supportsVision: false)
            ]
        case .github:
            return [
                CloudModel(provider: .github, modelID: "openai/gpt-4.1", displayName: "GPT-4.1 (GitHub Free)", contextLength: 128_000, supportsTools: true, supportsThinking: false, supportsVision: true),
                CloudModel(provider: .github, modelID: "openai/gpt-4.1-mini", displayName: "GPT-4.1 Mini (GitHub Free)", contextLength: 128_000, supportsTools: true, supportsThinking: false, supportsVision: true),
                CloudModel(provider: .github, modelID: "deepseek/DeepSeek-R1", displayName: "DeepSeek R1 (GitHub Free)", contextLength: 128_000, supportsTools: false, supportsThinking: true, supportsVision: false),
                CloudModel(provider: .github, modelID: "meta/Llama-3.3-70B-Instruct", displayName: "Llama 3.3 70B (GitHub Free)", contextLength: 128_000, supportsTools: true, supportsThinking: false, supportsVision: false),
                CloudModel(provider: .github, modelID: "mistral-ai/Codestral-2501", displayName: "Codestral 2501 (GitHub Free)", contextLength: 256_000, supportsTools: false, supportsThinking: false, supportsVision: false)
            ]
        case .cerebras:
            return [
                CloudModel(provider: .cerebras, modelID: "qwen-3-coder-480b", displayName: "Qwen 3 Coder 480B", contextLength: 131_072, supportsTools: true, supportsThinking: false, supportsVision: false),
                CloudModel(provider: .cerebras, modelID: "llama-3.3-70b", displayName: "Llama 3.3 70B", contextLength: 128_000, supportsTools: true, supportsThinking: false, supportsVision: false),
                CloudModel(provider: .cerebras, modelID: "gpt-oss-120b", displayName: "GPT-OSS 120B", contextLength: 131_072, supportsTools: true, supportsThinking: true, supportsVision: false)
            ]
        case .mistral:
            return [
                CloudModel(provider: .mistral, modelID: "devstral-small-latest", displayName: "Devstral Small (Code Agent)", contextLength: 128_000, supportsTools: true, supportsThinking: false, supportsVision: false),
                CloudModel(provider: .mistral, modelID: "codestral-latest", displayName: "Codestral Latest", contextLength: 256_000, supportsTools: true, supportsThinking: false, supportsVision: false),
                CloudModel(provider: .mistral, modelID: "mistral-small-latest", displayName: "Mistral Small Latest", contextLength: 128_000, supportsTools: true, supportsThinking: false, supportsVision: true)
            ]
        }
    }
}

struct CloudModel: Identifiable, Hashable, Codable, Sendable {
    var provider: CloudProviderID
    var modelID: String
    var displayName: String
    var contextLength: Int
    var supportsTools: Bool
    var supportsThinking: Bool
    var supportsVision: Bool

    /// Namespaced identifier stored in settings.selectedModel so local Ollama tags never collide.
    var id: String { "cloud:\(provider.rawValue):\(modelID)" }

    var contextLabel: String {
        if contextLength >= 1_000_000 { return "1M ctx" }
        if contextLength >= 1000 { return "\(contextLength / 1000)K ctx" }
        return "\(contextLength) ctx"
    }

    var capabilities: Set<String> {
        var s: Set<String> = ["completion"]
        if supportsTools { s.insert("tools") }
        if supportsThinking { s.insert("thinking") }
        if supportsVision { s.insert("vision") }
        return s
    }

    static func parseSelectionID(_ raw: String) -> (provider: CloudProviderID, modelID: String)? {
        guard raw.hasPrefix("cloud:") else { return nil }
        let rest = raw.dropFirst("cloud:".count)
        guard let sep = rest.firstIndex(of: ":") else { return nil }
        let provStr = String(rest[..<sep])
        let modelID = String(rest[rest.index(after: sep)...])
        guard let prov = CloudProviderID(rawValue: provStr), !modelID.isEmpty else { return nil }
        return (prov, modelID)
    }
}

// MARK: - Apple Keychain + Owner-Only Local API Key Store (With Automatic Migration)

enum ProviderKeyStore {
    private static var keysURL: URL {
        dataFolder.appending(path: "provider-keys.json")
    }

    static func loadAll() -> [CloudProviderID: String] {
        var out: [CloudProviderID: String] = [:]

        // 1. Load from macOS Keychain first (non-QA production builds)
        for p in CloudProviderID.allCases {
            if let secret = KeychainKeyStore.load(account: p.rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !secret.isEmpty {
                out[p] = secret
            }
        }

        // 2. Load any legacy plaintext keys from provider-keys.json and migrate into Keychain
        if let data = try? Data(contentsOf: keysURL),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var migratedAny = false
            for (k, v) in raw {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if let pid = CloudProviderID(rawValue: k), !trimmed.isEmpty, out[pid] == nil {
                    out[pid] = trimmed
                    if KeychainKeyStore.save(trimmed, account: pid.rawValue) {
                        migratedAny = true
                    }
                }
            }
            #if !QA
            if migratedAny {
                try? FileManager.default.removeItem(at: keysURL)
                AppLogger.shared.info("keys", "Migrated provider API keys securely into macOS Keychain.")
            }
            #endif
        }
        return out
    }

    static func saveAll(_ keys: [CloudProviderID: String]) throws {
        #if QA
        try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var dict: [String: String] = [:]
        for (k, v) in keys {
            let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { dict[k.rawValue] = clean }
        }
        let data = try JSONEncoder().encode(dict)
        try data.write(to: keysURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keysURL.path)
        #else
        var allSavedInKeychain = true
        for p in CloudProviderID.allCases {
            let clean = (keys[p] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty {
                KeychainKeyStore.delete(account: p.rawValue)
            } else if !KeychainKeyStore.save(clean, account: p.rawValue) {
                allSavedInKeychain = false
            }
        }
        if allSavedInKeychain {
            try? FileManager.default.removeItem(at: keysURL)
        } else {
            // Fallback to owner-only 0600 file if Keychain access is restricted
            try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var dict: [String: String] = [:]
            for (k, v) in keys {
                let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { dict[k.rawValue] = clean }
            }
            let data = try JSONEncoder().encode(dict)
            try data.write(to: keysURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keysURL.path)
        }
        #endif
    }
}

// MARK: - OpenAI-Compatible Free Cloud Client (Discovery + Streaming + Tool Calls)

enum CloudClient {
    private static func makeSession() -> URLSession {
        let conf = URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForRequest = 120
        return URLSession(configuration: conf)
    }

    /// Publicly fetches live $0.00 free models from OpenRouter (works even before entering an API key).
    static func fetchOpenRouterFreeModels() async -> [CloudModel] {
        guard let url = URL(string: "https://openrouter.ai/api/v1/models") else {
            return CloudProviderID.openrouter.defaultModels
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("LambDa/3.0", forHTTPHeaderField: "User-Agent")
        let session = makeSession()
        defer { session.invalidateAndCancel() }

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = obj["data"] as? [[String: Any]] else {
            return CloudProviderID.openrouter.defaultModels
        }

        var models: [CloudModel] = []
        for entry in entries {
            guard let id = entry["id"] as? String else { continue }
            // Skip alias duplicates (~...) and audio/music-only models (lyria)
            if id.hasPrefix("~") || id.lowercased().contains("lyria") { continue }
            let pricing = entry["pricing"] as? [String: Any] ?? [:]
            let promptPrice = "\(pricing["prompt"] ?? "")"
            let compPrice = "\(pricing["completion"] ?? "")"
            guard promptPrice == "0" && compPrice == "0" else { continue }

            let name = (entry["name"] as? String) ?? id
            let cleanName = name
                .replacingOccurrences(of: " (free)", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespaces)
            let ctx = (entry["context_length"] as? Int) ?? 128_000
            let params = Set((entry["supported_parameters"] as? [String]) ?? [])
            let arch = entry["architecture"] as? [String: Any] ?? [:]
            let inputMods = Set((arch["input_modalities"] as? [String]) ?? [])
            let supportsTools = params.contains("tools")
            let supportsThink = params.contains("reasoning") || params.contains("include_reasoning")
                || id.lowercased().contains("r1") || id.lowercased().contains("think") || id.lowercased().contains("gemma-4")
            let supportsVision = inputMods.contains("image") || id.lowercased().contains("-vl")

            models.append(CloudModel(
                provider: .openrouter,
                modelID: id,
                displayName: cleanName + " (Free)",
                contextLength: ctx,
                supportsTools: supportsTools,
                supportsThinking: supportsThink,
                supportsVision: supportsVision
            ))
        }

        if models.isEmpty { return CloudProviderID.openrouter.defaultModels }
        return models.sorted { a, b in
            if a.modelID == "openrouter/free" { return true }
            if b.modelID == "openrouter/free" { return false }
            if a.supportsTools != b.supportsTools { return a.supportsTools }
            return a.contextLength > b.contextLength
        }
    }

    /// Fetches available models for a configured provider (and validates the API key).
    static func fetchModels(for provider: CloudProviderID, apiKey: String) async throws -> [CloudModel] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ChatIssue.message("Enter an API key first.") }

        let session = makeSession()
        defer { session.invalidateAndCancel() }

        switch provider {
        case .openrouter:
            // Validate key against OpenRouter auth endpoint, then return live free models
            let authURL = URL(string: "https://openrouter.ai/api/v1/auth/key")!
            var req = URLRequest(url: authURL, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw ChatIssue.message("OpenRouter rejected this key (HTTP \(http.statusCode)).")
            }
            return await fetchOpenRouterFreeModels()

        case .gemini:
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models")!
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            let req = URLRequest(url: comps.url!, timeoutInterval: 10)
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw ChatIssue.message("Google AI Studio rejected this key (HTTP \(http.statusCode)).")
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = obj["models"] as? [[String: Any]] else {
                return provider.defaultModels
            }
            var found: [CloudModel] = []
            for item in list {
                guard let fullName = item["name"] as? String else { continue }
                let methods = (item["supportedGenerationMethods"] as? [String]) ?? []
                guard methods.contains("generateContent") else { continue }
                let shortID = fullName.replacingOccurrences(of: "models/", with: "")
                let lower = shortID.lowercased()
                guard lower.hasPrefix("gemini-2") || lower.hasPrefix("gemini-3") || lower.contains("flash") || lower.contains("pro") else { continue }
                if lower.contains("embedding") || lower.contains("tts") || lower.contains("image") || lower.contains("audio") || lower.contains("live") || lower.contains("robotics") { continue }
                let title = (item["displayName"] as? String) ?? shortID
                let ctx = (item["inputTokenLimit"] as? Int) ?? 1_048_576
                let isThink = lower.contains("2.5") || lower.contains("3") || lower.contains("thinking")
                found.append(CloudModel(
                    provider: .gemini,
                    modelID: shortID,
                    displayName: title,
                    contextLength: ctx,
                    supportsTools: true,
                    supportsThinking: isThink,
                    supportsVision: true
                ))
            }
            if found.isEmpty { return provider.defaultModels }
            // Put flagship 2.5/3 flash & pro first
            return Array(found.sorted { a, b in
                func score(_ id: String) -> Int {
                    if id == "gemini-2.5-flash" { return 0 }
                    if id == "gemini-2.5-pro" { return 1 }
                    if id.contains("gemini-3") { return 2 }
                    if id.contains("2.5-flash-lite") { return 3 }
                    return 4
                }
                let sa = score(a.modelID), sb = score(b.modelID)
                return sa != sb ? sa < sb : a.modelID < b.modelID
            }.prefix(10))

        case .groq, .cerebras, .mistral:
            let modelsURLStr: String = switch provider {
            case .groq: "https://api.groq.com/openai/v1/models"
            case .cerebras: "https://api.cerebras.ai/v1/models"
            case .mistral: "https://api.mistral.ai/v1/models"
            default: ""
            }
            var req = URLRequest(url: URL(string: modelsURLStr)!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw ChatIssue.message("\(provider.displayName) rejected this key (HTTP \(http.statusCode)).")
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entries = obj["data"] as? [[String: Any]] else {
                return provider.defaultModels
            }
            var found: [CloudModel] = []
            for entry in entries {
                guard let id = entry["id"] as? String else { continue }
                let lower = id.lowercased()
                if lower.contains("whisper") || lower.contains("tts") || lower.contains("guard") || lower.contains("embed") || lower.contains("moderation") || lower.contains("ocr") || lower.contains("voxtral") {
                    continue
                }
                let ctx = (entry["context_window"] as? Int) ?? (entry["max_context_length"] as? Int) ?? 128_000
                let nice = id.split(separator: "/").last.map(String.init) ?? id
                let isThink = lower.contains("qwen3") || lower.contains("qwen-3") || lower.contains("r1") || lower.contains("gpt-oss") || lower.contains("magistral")
                let isVision = lower.contains("vision") || lower.contains("pixtral") || lower.contains("llama-4")
                found.append(CloudModel(
                    provider: provider,
                    modelID: id,
                    displayName: nice,
                    contextLength: ctx,
                    supportsTools: true,
                    supportsThinking: isThink,
                    supportsVision: isVision
                ))
            }
            if found.isEmpty { return provider.defaultModels }
            // Keep curated defaults prioritized if present
            let preferredOrder = provider.defaultModels.map(\.modelID)
            return Array(found.sorted { a, b in
                let ia = preferredOrder.firstIndex(of: a.modelID) ?? 999
                let ib = preferredOrder.firstIndex(of: b.modelID) ?? 999
                if ia != ib { return ia < ib }
                return a.modelID < b.modelID
            }.prefix(12))

        case .github:
            // GitHub Models validates tokens on chat/catalog; return curated free lineup after light header check
            var req = URLRequest(url: URL(string: "https://models.github.ai/catalog/models")!, timeoutInterval: 10)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403 {
                throw ChatIssue.message("GitHub rejected this token (HTTP \(http.statusCode)). Ensure models:read scope is enabled.")
            }
            return provider.defaultModels
        }
    }

    // MARK: - OpenAI-Compatible Message Translation & SSE Streaming

    /// Converts LambDa's internal Ollama-shaped messages into normalized OpenAI Chat Completions format.
    static func convertMessagesToOpenAI(_ messages: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var knownToolCallIDs: Set<String> = []
        for msg in messages {
            guard let role = msg["role"] as? String else { continue }
            if role == "tool" {
                let rawID = (msg["tool_call_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let callID = rawID.isEmpty ? "call_0" : rawID
                // Skip orphaned tool outputs whose call_id was dropped during context trimming
                if !knownToolCallIDs.isEmpty && !knownToolCallIDs.contains(callID) {
                    continue
                }
                let content = (msg["content"] as? String) ?? ""
                out.append([
                    "role": "tool",
                    "tool_call_id": callID,
                    "content": content.isEmpty ? "(no output)" : content
                ])
            } else if role == "assistant", let rawCalls = msg["tool_calls"] as? [[String: Any]], !rawCalls.isEmpty {
                var openAICalls: [[String: Any]] = []
                for (i, c) in rawCalls.enumerated() {
                    let rawID = (c["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let id = rawID.isEmpty ? "call_\(i)" : rawID
                    knownToolCallIDs.insert(id)
                    let fn = c["function"] as? [String: Any] ?? [:]
                    let name = (fn["name"] as? String) ?? ""
                    let argsStr: String
                    if let s = fn["arguments"] as? String {
                        argsStr = s
                    } else if let dict = fn["arguments"] as? [String: Any],
                              let data = try? JSONSerialization.data(withJSONObject: dict),
                              let str = String(data: data, encoding: .utf8) {
                        argsStr = str
                    } else {
                        argsStr = "{}"
                    }
                    openAICalls.append([
                        "id": id,
                        "type": "function",
                        "function": ["name": name, "arguments": argsStr]
                    ])
                }
                let text = (msg["content"] as? String) ?? ""
                out.append([
                    "role": "assistant",
                    "content": text,
                    "tool_calls": openAICalls
                ])
            } else if role == "user", let images = msg["images"] as? [String], !images.isEmpty {
                let text = (msg["content"] as? String) ?? ""
                var parts: [[String: Any]] = [["type": "text", "text": text]]
                for b64 in images {
                    parts.append([
                        "type": "image_url",
                        "image_url": ["url": "data:image/jpeg;base64,\(b64)"]
                    ])
                }
                out.append(["role": "user", "content": parts])
            } else {
                let text = (msg["content"] as? String) ?? ""
                out.append(["role": role, "content": text])
            }
        }
        return out
    }

    static func streamTurn(
        provider: CloudProviderID,
        modelID: String,
        apiKey: String,
        messages: [[String: Any]],
        tools: [[String: Any]]?,
        maxTokens: Int,
        temperature: Double,
        endpointOverride: String? = nil,
        maxRetries: Int = 2,
        initialTimeoutSeconds: Double = 45,
        interTokenTimeoutSeconds: Double = 35,
        onRetryNotice: (@MainActor (String) -> Void)? = nil,
        onThinking: @MainActor (String) -> Void,
        onContent: @MainActor (String) -> Void
    ) async throws -> TurnResult {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw ChatIssue.message("Missing free API key for \(provider.displayName). Open Settings (⌘,) → Free Online to add one.")
        }
        let targetEndpoint = endpointOverride ?? provider.chatEndpoint
        guard let url = URL(string: targetEndpoint) else {
            throw ChatIssue.message("Invalid endpoint for \(provider.displayName).")
        }

        var body: [String: Any] = [
            "model": modelID,
            "messages": convertMessagesToOpenAI(messages),
            "stream": true,
            "temperature": temperature,
            "max_tokens": maxTokens
        ]
        if let tools, !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        let encodedBody = try JSONSerialization.data(withJSONObject: body)

        var lastError: Error = ChatIssue.message("\(provider.displayName) failed to respond.")

        for attempt in 0...max(0, maxRetries) {
            try Task.checkCancellation()

            var req = URLRequest(url: url, timeoutInterval: max(60, initialTimeoutSeconds + 30))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("LambDa/4.0", forHTTPHeaderField: "User-Agent")
            if provider == .openrouter {
                req.setValue("https://lambda-app.local", forHTTPHeaderField: "HTTP-Referer")
                req.setValue("LambDa", forHTTPHeaderField: "X-Title")
            }
            req.httpBody = encodedBody

            let session = makeSession()
            let watchdog = StreamStallWatchdog()
            defer {
                watchdog.stop()
                session.invalidateAndCancel()
            }

            let startTime = Date()
            var emittedAnyOutput = false

            do {
                watchdog.start(
                    initialTimeoutSeconds: initialTimeoutSeconds,
                    interTokenTimeoutSeconds: interTokenTimeoutSeconds
                ) {
                    session.invalidateAndCancel()
                }

                let (bytes, response) = try await session.bytes(for: req)
                watchdog.tick()

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    var errBody = ""
                    for try await line in bytes.lines {
                        errBody += line
                        if errBody.count > 600 { break }
                    }
                    watchdog.stop()

                    if StreamRetryPolicy.isRetryableHTTPStatus(http.statusCode) && attempt < maxRetries {
                        let waitSecs = StreamRetryPolicy.backoffSeconds(
                            attempt: attempt,
                            retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After")
                        )
                        AppLogger.shared.warn("cloud", "\(provider.shortName) HTTP \(http.statusCode) on attempt \(attempt + 1); retrying in \(String(format: "%.1fs", waitSecs))")
                        await onRetryNotice?("\(provider.shortName) busy (HTTP \(http.statusCode)) — retrying in \(Int(ceil(waitSecs)))s…")
                        try await Task.sleep(for: .milliseconds(Int(waitSecs * 1000)))
                        continue
                    }

                    if http.statusCode == 401 || http.statusCode == 403 {
                        throw ChatIssue.message("\(provider.displayName) rejected the API key (HTTP \(http.statusCode)). Update it in Settings (⌘,) → Free Online.")
                    }
                    if http.statusCode == 429 {
                        throw ChatIssue.message("Free tier rate limit reached on \(provider.displayName). Retry shortly or switch models below.")
                    }
                    if let data = errBody.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let errObj = obj["error"] as? [String: Any],
                       let msg = errObj["message"] as? String {
                        throw ChatIssue.message("\(provider.displayName): \(msg)")
                    }
                    throw ChatIssue.message("\(provider.displayName) returned HTTP \(http.statusCode).")
                }

                var fullContent = ""
                var fullThinking = ""
                var splitter = ThinkTagSplitter()
                var evalCount: Int? = nil

                struct PartialToolCall {
                    var id: String = ""
                    var name: String = ""
                    var arguments: String = ""
                }
                var partials: [Int: PartialToolCall] = [:]

                for try await rawLine in bytes.lines {
                    try Task.checkCancellation()
                    watchdog.tick()
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard line.hasPrefix("data:") else { continue }
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" { break }
                    guard let data = payload.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        continue
                    }

                    if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String {
                        throw ChatIssue.message("\(provider.displayName): \(msg)")
                    }
                    if let usage = obj["usage"] as? [String: Any], let compTok = usage["completion_tokens"] as? Int {
                        evalCount = compTok
                    }

                    guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { continue }
                    let delta = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any]) ?? [:]

                    let thinkPiece = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String) ?? ""
                    if !thinkPiece.isEmpty {
                        emittedAnyOutput = true
                        fullThinking += thinkPiece
                        await onThinking(thinkPiece)
                    }

                    if let contentPiece = delta["content"] as? String, !contentPiece.isEmpty {
                        emittedAnyOutput = true
                        let split = splitter.push(contentPiece)
                        if !split.thinking.isEmpty {
                            fullThinking += split.thinking
                            await onThinking(split.thinking)
                        }
                        if !split.content.isEmpty {
                            fullContent += split.content
                            await onContent(split.content)
                        }
                    }

                    if let tcArray = delta["tool_calls"] as? [[String: Any]] {
                        emittedAnyOutput = true
                        for (fallbackIdx, tc) in tcArray.enumerated() {
                            let idx = (tc["index"] as? Int) ?? fallbackIdx
                            var cur = partials[idx] ?? PartialToolCall()
                            if let id = tc["id"] as? String, !id.isEmpty { cur.id = id }
                            if let fn = tc["function"] as? [String: Any] {
                                if let name = fn["name"] as? String, !name.isEmpty { cur.name += name }
                                if let args = fn["arguments"] as? String { cur.arguments += args }
                            }
                            partials[idx] = cur
                        }
                    }
                }

                watchdog.stop()
                if watchdog.didStall {
                    throw ChatIssue.message("\(provider.displayName) stream stalled without sending data.")
                }

                let flushed = splitter.flush()
                if !flushed.thinking.isEmpty {
                    fullThinking += flushed.thinking
                    await onThinking(flushed.thinking)
                }
                if !flushed.content.isEmpty {
                    fullContent += flushed.content
                    await onContent(flushed.content)
                }

                // Assemble finalized tool calls — preserve JSON parse errors explicitly so the agent loop can self-repair!
                var toolCalls: [RawToolCall] = []
                for idx in partials.keys.sorted() {
                    guard let p = partials[idx], !p.name.isEmpty else { continue }
                    let callID = p.id.isEmpty ? "call_\(UUID().uuidString.prefix(8))_\(idx)" : p.id
                    let trimmedArgs = p.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                    var argsDict: [String: Any] = [:]
                    var parseErr: String? = nil
                    if !trimmedArgs.isEmpty {
                        if let d = trimmedArgs.data(using: .utf8),
                           let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                            argsDict = parsed
                        } else {
                            parseErr = "Malformed JSON arguments: \(trimmedArgs.prefix(120))"
                            AppLogger.shared.warn("tools", "Malformed cloud tool args for \(p.name): \(trimmedArgs.prefix(120))")
                        }
                    }
                    let rawDict: [String: Any] = [
                        "id": callID,
                        "function": ["index": idx, "name": p.name, "arguments": argsDict]
                    ]
                    toolCalls.append(RawToolCall(id: callID, name: p.name, arguments: argsDict, rawDict: rawDict, parseError: parseErr))
                }

                let elapsedNS = Int64(Date().timeIntervalSince(startTime) * 1_000_000_000.0)
                let estTokens = evalCount ?? max(1, (fullContent.count + fullThinking.count) / 4)

                return TurnResult(
                    content: fullContent.trimmingCharacters(in: .whitespacesAndNewlines),
                    thinking: fullThinking.trimmingCharacters(in: .whitespacesAndNewlines),
                    toolCalls: toolCalls,
                    evalCount: estTokens,
                    evalDurationNS: elapsedNS
                )
            } catch {
                watchdog.stop()
                if Task.isCancelled { throw error }
                if watchdog.didStall {
                    let stallErr = ChatIssue.message("\(provider.displayName) stream stalled (timed out without sending tokens). Try again or switch models.")
                    lastError = stallErr
                    if !emittedAnyOutput && attempt < maxRetries {
                        let waitSecs = StreamRetryPolicy.backoffSeconds(attempt: attempt, retryAfterHeader: nil)
                        AppLogger.shared.warn("cloud", "\(provider.shortName) stalled on attempt \(attempt + 1); retrying")
                        await onRetryNotice?("\(provider.shortName) stalled — retrying…")
                        try await Task.sleep(for: .milliseconds(Int(waitSecs * 1000)))
                        continue
                    }
                    throw stallErr
                }
                if error is ChatIssue {
                    throw error
                }
                lastError = ChatIssue.message("Could not connect to \(provider.displayName) (\(error.localizedDescription)). Check internet or switch models.")
                if !emittedAnyOutput && attempt < maxRetries {
                    let waitSecs = StreamRetryPolicy.backoffSeconds(attempt: attempt, retryAfterHeader: nil)
                    AppLogger.shared.warn("cloud", "\(provider.shortName) transient transport error on attempt \(attempt + 1): \(error.localizedDescription)")
                    await onRetryNotice?("Connection hiccup on \(provider.shortName) — retrying…")
                    try await Task.sleep(for: .milliseconds(Int(waitSecs * 1000)))
                    continue
                }
                throw lastError
            }
        }
        throw lastError
    }
}
