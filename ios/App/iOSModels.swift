import Foundation

enum LambDaIssue: LocalizedError, Sendable {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

enum IOSProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini
    case openrouter
    case groq
    case github
    case cerebras
    case mistral
    case ollama

    var id: String { rawValue }
    var isCloud: Bool { self != .ollama }

    var displayName: String {
        switch self {
        case .gemini: return "Google Gemini (Free)"
        case .openrouter: return "OpenRouter Free"
        case .groq: return "Groq (Free)"
        case .github: return "GitHub Models (Free)"
        case .cerebras: return "Cerebras (Free)"
        case .mistral: return "Mistral (Free)"
        case .ollama: return "Home Mac (Ollama)"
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
        case .ollama: return "Home Mac"
        }
    }

    var friendlySubtitle: String {
        switch self {
        case .gemini: return "Best for everyday chat, photos, recipes & coding — 100% free tier"
        case .openrouter: return "Auto-discovers live $0.00 frontier models (Gemma 4, Nemotron, GLM)"
        case .groq: return "Super fast replies with Llama 3.3 70B & Qwen 3"
        case .github: return "Free with any GitHub account (GPT-4.1, DeepSeek R1)"
        case .cerebras: return "Blazing fast coding & answers"
        case .mistral: return "Great everyday & coding assistant"
        case .ollama: return "Connect over Home Wi-Fi to your Mac running Ollama"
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
        case .ollama: return ""
        }
    }

    var keyURL: URL? {
        switch self {
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .openrouter: return URL(string: "https://openrouter.ai/keys")
        case .groq: return URL(string: "https://console.groq.com/keys")
        case .github: return URL(string: "https://github.com/settings/tokens")
        case .cerebras: return URL(string: "https://cloud.cerebras.ai/")
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys")
        case .ollama: return nil
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .gemini: return "AIza…"
        case .openrouter: return "sk-or-v1-…"
        case .groq: return "gsk_…"
        case .github: return "github_pat_…"
        case .cerebras: return "csk-…"
        case .mistral: return "Mistral key…"
        case .ollama: return ""
        }
    }

    var defaultModels: [IOSModelOption] {
        switch self {
        case .gemini:
            return [
                IOSModelOption(provider: .gemini, modelID: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash", supportsVision: true, supportsThinking: true),
                IOSModelOption(provider: .gemini, modelID: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro", supportsVision: true, supportsThinking: true),
                IOSModelOption(provider: .gemini, modelID: "gemini-2.5-flash-lite", displayName: "Gemini 2.5 Fast", supportsVision: true, supportsThinking: false)
            ]
        case .openrouter:
            return [
                IOSModelOption(provider: .openrouter, modelID: "openrouter/free", displayName: "OpenRouter Free Auto", supportsVision: false, supportsThinking: true),
                IOSModelOption(provider: .openrouter, modelID: "google/gemma-4-31b-it:free", displayName: "Gemma 4 31B (Free)", supportsVision: true, supportsThinking: true),
                IOSModelOption(provider: .openrouter, modelID: "nvidia/nemotron-3-ultra-550b-a55b:free", displayName: "Nemotron 3 Ultra (Free)", supportsVision: false, supportsThinking: true)
            ]
        case .groq:
            return [
                IOSModelOption(provider: .groq, modelID: "llama-3.3-70b-versatile", displayName: "Llama 3.3 70B", supportsVision: false, supportsThinking: false),
                IOSModelOption(provider: .groq, modelID: "qwen/qwen3-32b", displayName: "Qwen 3 32B", supportsVision: false, supportsThinking: true)
            ]
        case .github:
            return [
                IOSModelOption(provider: .github, modelID: "openai/gpt-4.1", displayName: "GPT-4.1 (Free)", supportsVision: true, supportsThinking: false),
                IOSModelOption(provider: .github, modelID: "openai/gpt-4.1-mini", displayName: "GPT-4.1 Mini (Free)", supportsVision: true, supportsThinking: false),
                IOSModelOption(provider: .github, modelID: "deepseek/DeepSeek-R1", displayName: "DeepSeek R1 (Free)", supportsVision: false, supportsThinking: true)
            ]
        case .cerebras:
            return [
                IOSModelOption(provider: .cerebras, modelID: "qwen-3-coder-480b", displayName: "Qwen 3 Coder 480B", supportsVision: false, supportsThinking: false),
                IOSModelOption(provider: .cerebras, modelID: "llama-3.3-70b", displayName: "Llama 3.3 70B", supportsVision: false, supportsThinking: false)
            ]
        case .mistral:
            return [
                IOSModelOption(provider: .mistral, modelID: "mistral-small-latest", displayName: "Mistral Small", supportsVision: true, supportsThinking: false),
                IOSModelOption(provider: .mistral, modelID: "codestral-latest", displayName: "Codestral", supportsVision: false, supportsThinking: false)
            ]
        case .ollama:
            return []
        }
    }
}

struct IOSModelOption: Identifiable, Hashable, Codable, Sendable {
    var provider: IOSProviderID
    var modelID: String
    var displayName: String
    var supportsVision: Bool
    var supportsThinking: Bool
    var id: String { "\(provider.rawValue):\(modelID)" }
}

struct IOSMessage: Identifiable, Codable, Sendable {
    var id = UUID()
    var role: String
    var content: String
    var thinking: String? = nil
    var imageBase64: String? = nil
    var modelLabel: String? = nil
    var createdAt: Date = Date()
}

struct IOSChat: Identifiable, Codable, Sendable {
    var id = UUID()
    var messages: [IOSMessage] = []
    var customTitle: String? = nil
    var isPinned: Bool = false
    var updatedAt: Date = Date()

    var title: String {
        if let custom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        guard let first = messages.first?.content else { return "New Chat" }
        let single = first.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return single.isEmpty ? "New Chat" : String(single.prefix(48))
    }
}

enum IOSTextScale: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard = "Standard"
    case large = "Large"
    case extraLarge = "Extra Large"
    var id: String { rawValue }
    var bodySize: CGFloat {
        switch self {
        case .standard: return 16
        case .large: return 18.5
        case .extraLarge: return 21
        }
    }
}

enum IOSAppMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case everyday = "Everyday"
    case code = "Code"
    var id: String { rawValue }
}

struct IOSSettings: Codable, Equatable, Sendable {
    var selectedModelID: String = "gemini:gemini-2.5-flash"
    var appMode: IOSAppMode = .everyday
    var textScale: IOSTextScale = .standard
    var homeMacOllamaURL: String = ""
    var autoReadAloud: Bool = false
}

enum IOSStorage {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appending(path: "LambDa")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var chatsURL: URL { folder.appending(path: "chats.json") }
    static var settingsURL: URL { folder.appending(path: "settings.json") }
    static var keysURL: URL { folder.appending(path: "keys.json") }

    static func loadKeys() -> [IOSProviderID: String] {
        guard let data = try? Data(contentsOf: keysURL),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var out: [IOSProviderID: String] = [:]
        for (k, v) in raw where !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let pid = IOSProviderID(rawValue: k) { out[pid] = v }
        }
        return out
    }

    static func saveKeys(_ keys: [IOSProviderID: String]) {
        var raw: [String: String] = [:]
        for (k, v) in keys {
            let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { raw[k.rawValue] = clean }
        }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: keysURL, options: [.atomic, .completeFileProtection])
        }
    }
}
