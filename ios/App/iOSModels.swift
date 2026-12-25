import Foundation
import Security

enum LambDaIssue: LocalizedError, Sendable {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

enum IOSPrivacyTier: String, Codable, Equatable, Sendable {
    case privateOnDevice
    case privateHomeWiFi
    case cloudNoTraining
    case cloudMayLog

    var isPrivate: Bool {
        self == .privateOnDevice || self == .privateHomeWiFi
    }

    var shortLabel: String {
        switch self {
        case .privateOnDevice: return "Private · On-Device"
        case .privateHomeWiFi: return "Private · Home Wi-Fi"
        case .cloudNoTraining: return "Free Cloud · No Training"
        case .cloudMayLog: return "Free Cloud · May Log"
        }
    }

    var compactBadge: String {
        switch self {
        case .privateOnDevice: return "Private"
        case .privateHomeWiFi: return "Home Wi-Fi"
        case .cloudNoTraining: return "No Train"
        case .cloudMayLog: return "May Log"
        }
    }

    var systemIcon: String {
        switch self {
        case .privateOnDevice, .privateHomeWiFi: return "lock.shield.fill"
        case .cloudNoTraining: return "cloud.fill"
        case .cloudMayLog: return "exclamationmark.icloud.fill"
        }
    }
}

enum IOSProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleOnDevice = "apple"
    case gemini
    case openrouter
    case groq
    case github
    case cerebras
    case mistral
    case ollama

    var id: String { rawValue }
    var isCloud: Bool { self != .ollama && self != .appleOnDevice }

    var privacyTier: IOSPrivacyTier {
        switch self {
        case .appleOnDevice: return .privateOnDevice
        case .ollama: return .privateHomeWiFi
        case .groq, .cerebras: return .cloudNoTraining
        case .gemini, .openrouter, .github, .mistral: return .cloudMayLog
        }
    }

    var privacyNote: String {
        switch self {
        case .appleOnDevice:
            return "Runs 100% inside your iPhone hardware sandbox. Nothing leaves your device."
        case .ollama:
            return "Runs privately on your own Mac over home Wi-Fi — never sent to outside servers."
        case .gemini:
            return "Google AI Studio free tier may log & train on prompts. Avoid sharing private medical or financial info."
        case .openrouter:
            return "OpenRouter :free models require prompt-logging consent with upstream providers."
        case .groq:
            return "Groq API policy: no training on API prompts (still processed on cloud servers)."
        case .github:
            return "GitHub Models free preview may retain telemetry/prompts under GitHub terms."
        case .cerebras:
            return "Cerebras API policy: no training on API prompts (still processed on cloud servers)."
        case .mistral:
            return "Mistral free tier allows Mistral to train on prompts. Avoid private personal details."
        }
    }

    var displayName: String {
        switch self {
        case .appleOnDevice: return "Apple On-Device"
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
        case .appleOnDevice: return "On-Device"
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
        case .appleOnDevice: return "100% private built-in Apple Intelligence — works even in Airplane Mode"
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
        case .appleOnDevice: return ""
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
        case .appleOnDevice: return nil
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
        case .appleOnDevice: return ""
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
        case .appleOnDevice:
            return [IOSModelOption.appleOnDevice]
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

    static let appleOnDevice = IOSModelOption(
        provider: .appleOnDevice,
        modelID: "on-device",
        displayName: "Apple On-Device",
        supportsVision: false,
        supportsThinking: false
    )
}

struct IOSMessage: Identifiable, Codable, Sendable {
    var id = UUID()
    var role: String
    var content: String
    var thinking: String? = nil
    var imageBase64: String? = nil
    var generatedImageBase64: String? = nil
    var generatedImageTitle: String? = nil
    var generatedImageSource: String? = nil
    var modelLabel: String? = nil
    var sources: [IOSWebSource]? = nil
    var createdAt: Date = Date()
}

struct IOSChat: Identifiable, Codable, Sendable {
    var id = UUID()
    var messages: [IOSMessage] = []
    var customTitle: String? = nil
    var ragDocuments: [IndexedDocument]? = nil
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
    var allowWebSearch: Bool = true
    var playBellSound: Bool = true

    enum CodingKeys: String, CodingKey {
        case selectedModelID, appMode, textScale, homeMacOllamaURL, autoReadAloud, allowWebSearch, playBellSound
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selectedModelID = try c.decodeIfPresent(String.self, forKey: .selectedModelID) ?? "gemini:gemini-2.5-flash"
        appMode = try c.decodeIfPresent(IOSAppMode.self, forKey: .appMode) ?? .everyday
        textScale = try c.decodeIfPresent(IOSTextScale.self, forKey: .textScale) ?? .standard
        homeMacOllamaURL = try c.decodeIfPresent(String.self, forKey: .homeMacOllamaURL) ?? ""
        autoReadAloud = try c.decodeIfPresent(Bool.self, forKey: .autoReadAloud) ?? false
        allowWebSearch = try c.decodeIfPresent(Bool.self, forKey: .allowWebSearch) ?? true
        playBellSound = try c.decodeIfPresent(Bool.self, forKey: .playBellSound) ?? true
    }
}

enum IOSStorage {
    private static let keychainService = "com.trentonrobison.lambda.ios.provider-keys"

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appending(path: "LambDa")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var chatsURL: URL { folder.appending(path: "chats.json") }
    static var chatsBackupURL: URL { folder.appending(path: "chats.json.bak") }
    static var settingsURL: URL { folder.appending(path: "settings.json") }
    static var keysURL: URL { folder.appending(path: "keys.json") }
    static var memoriesURL: URL { folder.appending(path: "memories.json") }

    static func loadMemories() -> [MemoryItem] {
        guard let data = try? Data(contentsOf: memoriesURL),
              let list = try? JSONDecoder().decode([MemoryItem].self, from: data) else { return [] }
        return list
    }

    static func saveMemories(_ items: [MemoryItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: memoriesURL, options: [.atomic, .completeFileProtection])
    }

    static func loadChatsWithBackupRecovery() -> [IOSChat] {
        if let data = try? Data(contentsOf: chatsURL),
           let dec = try? JSONDecoder().decode([IOSChat].self, from: data), !dec.isEmpty {
            return dec
        }
        if let data = try? Data(contentsOf: chatsBackupURL),
           let dec = try? JSONDecoder().decode([IOSChat].self, from: data), !dec.isEmpty {
            return dec
        }
        return [IOSChat()]
    }

    static func saveChats(_ chats: [IOSChat]) {
        guard let data = try? JSONEncoder().encode(chats) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: chatsURL.path) {
            try? fm.removeItem(at: chatsBackupURL)
            try? fm.copyItem(at: chatsURL, to: chatsBackupURL)
        }
        try? data.write(to: chatsURL, options: [.atomic, .completeFileProtection])
    }

    private static func keychainLoad(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let str = String(data: data, encoding: .utf8), !str.isEmpty else { return nil }
        return str
    }

    @discardableResult
    private static func keychainSave(_ value: String, account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        if SecItemUpdate(query as CFDictionary, attrs as CFDictionary) == errSecSuccess { return true }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    private static func keychainDelete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func loadKeys() -> [IOSProviderID: String] {
        var out: [IOSProviderID: String] = [:]
        for p in IOSProviderID.allCases where p.isCloud {
            if let k = keychainLoad(account: p.rawValue) {
                out[p] = k
            }
        }
        // Automatic one-time migration from legacy keys.json into Apple Keychain
        if let data = try? Data(contentsOf: keysURL),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var allMigrated = true
            for (k, v) in raw {
                let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, let pid = IOSProviderID(rawValue: k) else { continue }
                if out[pid] == nil {
                    out[pid] = clean
                    if !keychainSave(clean, account: pid.rawValue) { allMigrated = false }
                }
            }
            if allMigrated {
                try? FileManager.default.removeItem(at: keysURL)
            }
        }
        return out
    }

    static func saveKeys(_ keys: [IOSProviderID: String]) {
        var fallback: [String: String] = [:]
        var allKeychainOK = true
        for p in IOSProviderID.allCases where p.isCloud {
            let clean = (keys[p] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty {
                keychainDelete(account: p.rawValue)
            } else {
                fallback[p.rawValue] = clean
                if !keychainSave(clean, account: p.rawValue) { allKeychainOK = false }
            }
        }
        if allKeychainOK {
            try? FileManager.default.removeItem(at: keysURL)
        } else if let data = try? JSONEncoder().encode(fallback) {
            try? data.write(to: keysURL, options: [.atomic, .completeFileProtection])
        }
    }
}
