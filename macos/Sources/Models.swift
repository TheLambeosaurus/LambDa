import Foundation
import AppKit
import SwiftUI

// MARK: - Codex-Inspired Neutral Monochrome Design System

enum CodexTheme {
    private static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    static let sidebarBg = dynamic(
        dark: NSColor(red: 0.095, green: 0.095, blue: 0.105, alpha: 1),
        light: NSColor(red: 0.965, green: 0.965, blue: 0.972, alpha: 1)
    )
    static let canvasBg = dynamic(
        dark: NSColor(red: 0.122, green: 0.122, blue: 0.133, alpha: 1),
        light: NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    )
    static let inspectorBg = dynamic(
        dark: NSColor(red: 0.102, green: 0.102, blue: 0.112, alpha: 1),
        light: NSColor(red: 0.976, green: 0.976, blue: 0.982, alpha: 1)
    )
    static let cardBg = dynamic(
        dark: NSColor(red: 0.157, green: 0.157, blue: 0.172, alpha: 1),
        light: NSColor(red: 0.955, green: 0.955, blue: 0.962, alpha: 1)
    )
    static let elevatedBg = dynamic(
        dark: NSColor(red: 0.205, green: 0.205, blue: 0.224, alpha: 1),
        light: NSColor(red: 0.915, green: 0.915, blue: 0.928, alpha: 1)
    )
    static let border = dynamic(
        dark: NSColor.white.withAlphaComponent(0.095),
        light: NSColor.black.withAlphaComponent(0.095)
    )
    static let subtleHover = dynamic(
        dark: NSColor.white.withAlphaComponent(0.055),
        light: NSColor.black.withAlphaComponent(0.045)
    )
    static let primaryActionBg = dynamic(
        dark: NSColor.white,
        light: NSColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1)
    )
    static let primaryActionFg = dynamic(
        dark: NSColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1),
        light: NSColor.white
    )
    static let headerHeight: CGFloat = 44
}

#if QA
let dataFolder = FileManager.default.temporaryDirectory.appending(path: "LambDa-tests-" + UUID().uuidString)
#else
let dataFolder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/LambDa")
#endif

let legacyDataFolder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Everyday AI")
// Preserve Atlas Desk coordination lease path so local background workers keep yielding smoothly
let lease = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Everyday AI/active")

// MARK: - Core Chat & Message Models

enum ChatIssue: LocalizedError, Sendable {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

struct FileInput: Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var text: String?
    var image: String?
    var relativePath: String?
    var byteCount: Int {
        if let text { return text.utf8.count }
        if let image { return (image.count * 3) / 4 }
        return 0
    }
}

struct AttachmentRecord: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var relativePath: String?
    var text: String?
    var imageBase64: String?
    var imageFilename: String?
    var isImage: Bool { imageBase64 != nil || imageFilename != nil }

    var resolvedImageBase64: String? {
        if let imageBase64, !imageBase64.isEmpty { return imageBase64 }
        if let imageFilename, !imageFilename.isEmpty {
            return AttachmentDiskStore.loadBase64Image(filename: imageFilename)
        }
        return nil
    }
}

enum ToolStatus: String, Codable, Sendable {
    case pendingApproval
    case running
    case completed
    case rejected
    case failed
    case reverted
}

struct ToolActivity: Codable, Identifiable, Hashable, Sendable {
    var id: String = UUID().uuidString
    var name: String
    var summary: String
    var argumentsJSON: String
    var output: String = ""
    var status: ToolStatus = .running
    var filePath: String?
    var unifiedDiff: String?
    var oldContent: String?
    var newContent: String?
    var addedLines: Int = 0
    var removedLines: Int = 0
    var exitCode: Int?
    var durationSeconds: Double?
    var createdAt: Date = Date()
}

struct Message: Codable, Identifiable, Sendable {
    var id = UUID()
    var role: String
    var content: String
    var file: String?
    var sources: [Source]?
    var thinking: String?
    var attachments: [AttachmentRecord]?
    var toolCalls: [ToolActivity]?
    var generatedImages: [GeneratedImageRecord]?
    var subAgentRuns: [SubAgentRunRecord]?
    var modelName: String?
    var createdAt: Date?
    var tokenCount: Int?
    var tokensPerSecond: Double?
    var durationSeconds: Double?

    init(
        id: UUID = UUID(),
        role: String,
        content: String,
        file: String? = nil,
        sources: [Source]? = nil,
        thinking: String? = nil,
        attachments: [AttachmentRecord]? = nil,
        toolCalls: [ToolActivity]? = nil,
        generatedImages: [GeneratedImageRecord]? = nil,
        subAgentRuns: [SubAgentRunRecord]? = nil,
        modelName: String? = nil,
        createdAt: Date? = Date(),
        tokenCount: Int? = nil,
        tokensPerSecond: Double? = nil,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.file = file
        self.sources = sources
        self.thinking = thinking
        self.attachments = attachments
        self.toolCalls = toolCalls
        self.generatedImages = generatedImages
        self.subAgentRuns = subAgentRuns
        self.modelName = modelName
        self.createdAt = createdAt
        self.tokenCount = tokenCount
        self.tokensPerSecond = tokensPerSecond
        self.durationSeconds = durationSeconds
    }

    var effectivePromptForModel: String {
        var out = content
        if let attachments, !attachments.isEmpty {
            let textAttachments = attachments.compactMap { att -> String? in
                guard let t = att.text, !t.isEmpty else { return nil }
                let label = att.relativePath ?? att.name
                return "\n\n<attached_file name=\"\(label)\">\n\(t)\n</attached_file>"
            }
            if !textAttachments.isEmpty {
                out += textAttachments.joined()
            }
        }
        return out
    }
}

struct Chat: Codable, Identifiable, Sendable {
    var id = UUID()
    var messages = [Message]()
    var customTitle: String?
    var workspacePath: String?
    var worktreeBasePath: String?
    var spaceID: UUID?
    var ragDocuments: [IndexedDocument]?
    var modelOverride: String?
    var isPinned: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var title: String {
        if let custom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        guard let first = messages.first?.content else { return "New thread" }
        let singleLine = first
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.isEmpty { return "New thread" }
        return String(singleLine.prefix(120))
    }

    var workspaceName: String? {
        guard let workspacePath, !workspacePath.isEmpty else { return nil }
        return URL(fileURLWithPath: workspacePath).lastPathComponent
    }

    enum CodingKeys: String, CodingKey {
        case id, messages, customTitle, workspacePath, worktreeBasePath, spaceID, ragDocuments, modelOverride, isPinned, createdAt, updatedAt
    }

    init(
        id: UUID = UUID(),
        messages: [Message] = [],
        customTitle: String? = nil,
        workspacePath: String? = nil,
        worktreeBasePath: String? = nil,
        spaceID: UUID? = nil,
        ragDocuments: [IndexedDocument]? = nil,
        modelOverride: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.messages = messages
        self.customTitle = customTitle
        self.workspacePath = workspacePath
        self.worktreeBasePath = worktreeBasePath
        self.spaceID = spaceID
        self.ragDocuments = ragDocuments
        self.modelOverride = modelOverride
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        customTitle = try c.decodeIfPresent(String.self, forKey: .customTitle)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        worktreeBasePath = try c.decodeIfPresent(String.self, forKey: .worktreeBasePath)
        spaceID = try c.decodeIfPresent(UUID.self, forKey: .spaceID)
        ragDocuments = try c.decodeIfPresent([IndexedDocument].self, forKey: .ragDocuments)
        modelOverride = try c.decodeIfPresent(String.self, forKey: .modelOverride)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

// MARK: - Coding Mode, Persona & Settings

enum CodingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case agent = "Agent"
    case chat = "Chat"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .agent: return "hammer.fill"
        case .chat: return "bubble.left.and.bubble.right.fill"
        }
    }
    var subtitle: String {
        switch self {
        case .agent: return "Reads, searches, edits files & runs commands in workspace"
        case .chat: return "Pure offline coding & everyday conversation"
        }
    }
}

enum AssistantPersona: String, Codable, CaseIterable, Identifiable, Sendable {
    case codingAgent = "Coding Agent"
    case codeReviewer = "Code Reviewer"
    case architect = "System Architect"
    case everyday = "Everyday Assistant"

    var id: String { rawValue }

    var systemGuidance: String {
        switch self {
        case .codingAgent:
            return """
            You are LambDa, an elite software engineering assistant running on macOS. \
            Write clean, idiomatic, production-ready code with clear explanations. \
            When providing code, always label fenced code blocks with the language (and a filename comment or header when helpful). \
            When tools are available and a workspace folder is attached, inspect the real files before making assumptions, make minimal accurate edits, and verify with tests or commands when appropriate. \
            Never invent file paths, APIs, or test results you have not observed.
            """
        case .codeReviewer:
            return """
            You are LambDa acting as a thorough senior code reviewer on macOS. \
            Prioritize correctness bugs, edge cases, race conditions, security vulnerabilities, performance bottlenecks, and maintainability. \
            Cite exact file paths, line numbers, and concrete fixes with diff/code blocks. Skip nitpicks unless asked.
            """
        case .architect:
            return """
            You are LambDa acting as a principal software architect on macOS. \
            Focus on clean system boundaries, trade-offs, data modeling, failure modes, and pragmatic implementation plans. \
            Use structured markdown, crisp diagrams/tables, and concrete interfaces.
            """
        case .everyday:
            return """
            You are LambDa, a helpful, precise, and practical AI assistant running on this Mac. \
            Be clear, direct, and accurate. Format structured answers cleanly with Markdown.
            """
        }
    }
}

enum TemperaturePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case precise = "Precise (0.15)"
    case balanced = "Balanced (0.45)"
    case creative = "Creative (0.75)"

    var id: String { rawValue }
    var value: Double {
        switch self {
        case .precise: return 0.15
        case .balanced: return 0.45
        case .creative: return 0.75
        }
    }
}

enum ExperienceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case everyday = "Everyday"
    case code = "Code"
    var id: String { rawValue }
}

struct AppSettings: Codable, Equatable, Sendable {
    var ollamaBaseURL: String = "http://127.0.0.1:11434"
    var selectedModel: String = "gemma4:12b"
    var experienceMode: ExperienceMode = .code
    var codingMode: CodingMode = .agent
    var persona: AssistantPersona = .codingAgent
    var contextLength: Int = 8192
    var maxTokens: Int = 3072
    var temperature: TemperaturePreset = .precise
    var customInstructions: String = ""
    var autoApproveReads: Bool = true
    var autoApproveEdits: Bool = false
    var showRightPane: Bool = true
    var workbenchOnLeft: Bool = false
    var didUpgradeWorkbenchV37: Bool = true
    var didUpgradeWorkbenchV371: Bool = true
    var didUpgradeCodexLayoutV38: Bool = true
    var sendOnReturn: Bool = true
    var allowWebSearch: Bool = true
    var playBellSound: Bool = true
    var enableiCloudSync: Bool = false
    var shareOllamaOnLAN: Bool = false
    var hasCompletedOnboarding: Bool = false
    var idleUnloadMinutes: Int = 5
    var updateGitHubRepo: String = "TheLambeosaurus/LambDa"

    enum CodingKeys: String, CodingKey {
        case ollamaBaseURL, selectedModel, experienceMode, codingMode, persona, contextLength, maxTokens
        case temperature, customInstructions, autoApproveReads, autoApproveEdits, showRightPane
        case workbenchOnLeft, didUpgradeWorkbenchV37, didUpgradeWorkbenchV371, didUpgradeCodexLayoutV38
        case sendOnReturn, allowWebSearch, playBellSound, enableiCloudSync, shareOllamaOnLAN, hasCompletedOnboarding, idleUnloadMinutes, updateGitHubRepo
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ollamaBaseURL = try c.decodeIfPresent(String.self, forKey: .ollamaBaseURL) ?? "http://127.0.0.1:11434"
        selectedModel = try c.decodeIfPresent(String.self, forKey: .selectedModel) ?? "gemma4:12b"
        experienceMode = try c.decodeIfPresent(ExperienceMode.self, forKey: .experienceMode) ?? .code
        codingMode = try c.decodeIfPresent(CodingMode.self, forKey: .codingMode) ?? .agent
        persona = try c.decodeIfPresent(AssistantPersona.self, forKey: .persona) ?? .codingAgent
        contextLength = try c.decodeIfPresent(Int.self, forKey: .contextLength) ?? 8192
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? 3072
        temperature = try c.decodeIfPresent(TemperaturePreset.self, forKey: .temperature) ?? .precise
        customInstructions = try c.decodeIfPresent(String.self, forKey: .customInstructions) ?? ""
        autoApproveReads = try c.decodeIfPresent(Bool.self, forKey: .autoApproveReads) ?? true
        autoApproveEdits = try c.decodeIfPresent(Bool.self, forKey: .autoApproveEdits) ?? false
        let upgradedV38 = try c.decodeIfPresent(Bool.self, forKey: .didUpgradeCodexLayoutV38) ?? false
        if upgradedV38 {
            showRightPane = try c.decodeIfPresent(Bool.self, forKey: .showRightPane) ?? true
            workbenchOnLeft = try c.decodeIfPresent(Bool.self, forKey: .workbenchOnLeft) ?? false
        } else {
            // One-time v3.8 upgrade: canonical Codex 3-pane layout [Threads | Chat | Output & Browser]
            showRightPane = true
            workbenchOnLeft = false
        }
        didUpgradeWorkbenchV37 = true
        didUpgradeWorkbenchV371 = true
        didUpgradeCodexLayoutV38 = true
        sendOnReturn = try c.decodeIfPresent(Bool.self, forKey: .sendOnReturn) ?? true
        allowWebSearch = try c.decodeIfPresent(Bool.self, forKey: .allowWebSearch) ?? true
        playBellSound = try c.decodeIfPresent(Bool.self, forKey: .playBellSound) ?? true
        enableiCloudSync = try c.decodeIfPresent(Bool.self, forKey: .enableiCloudSync) ?? false
        shareOllamaOnLAN = try c.decodeIfPresent(Bool.self, forKey: .shareOllamaOnLAN) ?? false
        // Existing upgraded installations already know their way around; fresh installs see the 20s welcome wizard
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? true
        idleUnloadMinutes = try c.decodeIfPresent(Int.self, forKey: .idleUnloadMinutes) ?? 5
        let savedRepo = try c.decodeIfPresent(String.self, forKey: .updateGitHubRepo) ?? ""
        updateGitHubRepo = (savedRepo.isEmpty || savedRepo == "t1miller/LambDa") ? "TheLambeosaurus/LambDa" : savedRepo
    }
}

// MARK: - Right-Pane Output Artifacts

enum OutputArtifactKind: Hashable, Sendable {
    case code(language: String, code: String, filename: String?)
    case diff(path: String, unifiedDiff: String, added: Int, removed: Int, toolID: String, status: ToolStatus)
    case command(command: String, output: String, exitCode: Int?, duration: Double?, toolID: String, status: ToolStatus)
    case research(query: String, output: String, sources: [Source], toolID: String, status: ToolStatus)
}

struct OutputArtifact: Identifiable, Hashable, Sendable {
    var id: String
    var messageID: UUID
    var title: String
    var subtitle: String
    var kind: OutputArtifactKind
    var createdAt: Date

    var badge: String {
        switch kind {
        case .code(let lang, _, _): return lang.isEmpty ? "CODE" : lang.uppercased()
        case .diff(_, _, let add, let rem, _, _): return "+\(add) -\(rem)"
        case .command(_, _, let code, _, _, let status):
            if status == .running { return "RUNNING" }
            if status == .pendingApproval { return "APPROVAL" }
            if let code { return code == 0 ? "EXIT 0" : "EXIT \(code)" }
            return "CMD"
        case .research(_, _, let sources, _, let status):
            if status == .running { return "SEARCHING" }
            if !sources.isEmpty { return "\(sources.count) SRC" }
            return "WEB"
        }
    }
}

// MARK: - Ollama Model Registry & Hardware Fit

struct InstalledModel: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var sizeBytes: Int64
    var parameterSize: String
    var quantization: String
    var family: String
    var runner: String
    var capabilities: Set<String>
    var contextLength: Int?
    var modifiedAt: String?

    var sizeGB: Double { Double(sizeBytes) / 1_000_000_000.0 }
    var supportsVision: Bool { capabilities.contains("vision") }
    var supportsTools: Bool { capabilities.contains("tools") }
    var supportsThinking: Bool { capabilities.contains("thinking") }

    var displayName: String {
        if let match = CatalogModel.all.first(where: { $0.tag == name }) {
            return match.displayName
        }
        let parts = name.split(separator: ":", maxSplits: 1)
        let base = parts.first.map(String.init) ?? name
        let tag = parts.count > 1 ? String(parts[1]) : ""
        let prettyBase = base
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { w -> String in
                let s = String(w)
                if s.lowercased() == "r1" || s.lowercased() == "v2" { return s.uppercased() }
                return s.prefix(1).uppercased() + s.dropFirst()
            }
            .joined(separator: " ")
        if tag.isEmpty || tag == "latest" { return prettyBase }
        return "\(prettyBase) · \(tag.uppercased())"
    }

    var shortBadge: String {
        if !parameterSize.isEmpty { return parameterSize }
        let parts = name.split(separator: ":")
        return parts.count > 1 ? String(parts[1]).uppercased() : String(format: "%.1f GB", sizeGB)
    }

    var isCodingSpecialized: Bool {
        let lower = name.lowercased()
        return lower.contains("coder") || lower.contains("codestral") || lower.contains("devstral")
            || lower.contains("starcoder") || lower.contains("granite-code") || lower.contains("qwen3")
            || lower.contains("deepseek")
    }
}

struct RunningModel: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var sizeVRAM: Int64
    var contextLength: Int?
}

enum ModelCategory: String, CaseIterable, Identifiable, Sendable {
    case coding = "Coding Specialists"
    case agentic = "Agentic & Reasoning"
    case multimodal = "General & Vision"
    case lightweight = "Ultra-Fast Lightweight"
    var id: String { rawValue }
}

enum HardwareFit: Sendable {
    case great
    case tight
    case heavy

    var label: String {
        switch self {
        case .great: return "Great fit"
        case .tight: return "Tight fit"
        case .heavy: return "Needs more RAM"
        }
    }
}

struct CatalogModel: Identifiable, Hashable, Sendable {
    var id: String { tag }
    var tag: String
    var displayName: String
    var summary: String
    var sizeGB: Double
    var minRAMGB: Int
    var category: ModelCategory
    var tags: [String]
    var supportsTools: Bool
    var supportsThinking: Bool
    var supportsVision: Bool

    func fit(forRAMGB ram: Int) -> HardwareFit {
        if ram >= minRAMGB + 2 || (ram >= 16 && sizeGB <= 9.5) { return .great }
        if ram >= minRAMGB { return .tight }
        return .heavy
    }

    static let all: [CatalogModel] = [
        // Coding Specialists
        CatalogModel(
            tag: "qwen2.5-coder:7b",
            displayName: "Qwen 2.5 Coder 7B",
            summary: "Fast, razor-sharp code generation, refactoring, and bug fixing across 90+ languages.",
            sizeGB: 4.7, minRAMGB: 8, category: .coding,
            tags: ["Code", "Fast", "Tools"],
            supportsTools: true, supportsThinking: false, supportsVision: false
        ),
        CatalogModel(
            tag: "qwen2.5-coder:14b",
            displayName: "Qwen 2.5 Coder 14B",
            summary: "Heavyweight dedicated coding model with strong multi-file architecture and debugging.",
            sizeGB: 9.0, minRAMGB: 16, category: .coding,
            tags: ["Code", "Strong", "Tools"],
            supportsTools: true, supportsThinking: false, supportsVision: false
        ),
        CatalogModel(
            tag: "deepseek-coder-v2:16b",
            displayName: "DeepSeek Coder V2 16B",
            summary: "Mixture-of-Experts coding model combining broad language depth with fast local speeds.",
            sizeGB: 8.9, minRAMGB: 16, category: .coding,
            tags: ["Code", "MoE"],
            supportsTools: false, supportsThinking: false, supportsVision: false
        ),
        CatalogModel(
            tag: "codestral:22b",
            displayName: "Codestral 22B",
            summary: "Mistral's high-accuracy 22B code specialist. Best with 24 GB+ RAM or tighter context on 16 GB.",
            sizeGB: 12.6, minRAMGB: 20, category: .coding,
            tags: ["Code", "22B"],
            supportsTools: false, supportsThinking: false, supportsVision: false
        ),
        CatalogModel(
            tag: "devstral:latest",
            displayName: "Devstral 24B",
            summary: "Mistral's agentic software engineering model built for multi-step repo edits and tool loops.",
            sizeGB: 14.3, minRAMGB: 24, category: .coding,
            tags: ["Agentic", "Tools", "24B"],
            supportsTools: true, supportsThinking: false, supportsVision: false
        ),
        CatalogModel(
            tag: "qwen3-coder:latest",
            displayName: "Qwen 3 Coder 30B",
            summary: "Flagship 30B MoE coding agent for large repositories (recommended for 24–32 GB+ RAM).",
            sizeGB: 18.6, minRAMGB: 24, category: .coding,
            tags: ["Agentic", "MoE", "Tools"],
            supportsTools: true, supportsThinking: false, supportsVision: false
        ),

        // Agentic & Reasoning
        CatalogModel(
            tag: "qwen3.5:9b",
            displayName: "Qwen 3.5 9B",
            summary: "MLX-accelerated coding & agentic model with vision, tool calling, and toggleable reasoning.",
            sizeGB: 7.6, minRAMGB: 12, category: .agentic,
            tags: ["Agentic", "Vision", "Tools", "Think"],
            supportsTools: true, supportsThinking: true, supportsVision: true
        ),
        CatalogModel(
            tag: "qwen3:8b",
            displayName: "Qwen 3 8B",
            summary: "Balanced local workhorse with native tool calling and toggleable chain-of-thought reasoning.",
            sizeGB: 5.2, minRAMGB: 10, category: .agentic,
            tags: ["Think", "Tools", "Balanced"],
            supportsTools: true, supportsThinking: true, supportsVision: false
        ),
        CatalogModel(
            tag: "qwen3:14b",
            displayName: "Qwen 3 14B",
            summary: "Deep coding, planning, and debugging intelligence with native tool calling and thinking.",
            sizeGB: 9.3, minRAMGB: 16, category: .agentic,
            tags: ["Think", "Tools", "Strong"],
            supportsTools: true, supportsThinking: true, supportsVision: false
        ),
        CatalogModel(
            tag: "deepseek-r1:8b",
            displayName: "DeepSeek R1 8B",
            summary: "Focused chain-of-thought reasoner with tool calling for algorithms, proofs, and debugging.",
            sizeGB: 5.2, minRAMGB: 10, category: .agentic,
            tags: ["Reasoning", "Tools", "Think"],
            supportsTools: true, supportsThinking: true, supportsVision: false
        ),
        CatalogModel(
            tag: "deepseek-r1:14b",
            displayName: "DeepSeek R1 14B",
            summary: "Strong local reasoning specialist for hard engineering problems and system design.",
            sizeGB: 9.0, minRAMGB: 16, category: .agentic,
            tags: ["Reasoning", "Think", "Strong"],
            supportsTools: false, supportsThinking: true, supportsVision: false
        ),
        CatalogModel(
            tag: "phi4:14b",
            displayName: "Phi-4 14B",
            summary: "Microsoft's dense 14B model excelling at math, logic, and concise technical code.",
            sizeGB: 9.1, minRAMGB: 16, category: .agentic,
            tags: ["STEM", "Code"],
            supportsTools: false, supportsThinking: false, supportsVision: false
        ),

        // General & Vision
        CatalogModel(
            tag: "gemma4:12b",
            displayName: "Gemma 4 12B",
            summary: "Flagship local multimodal model with native vision, tool calling, thinking, and fast MLX speed.",
            sizeGB: 8.0, minRAMGB: 14, category: .multimodal,
            tags: ["Vision", "Tools", "Think"],
            supportsTools: true, supportsThinking: true, supportsVision: true
        ),
        CatalogModel(
            tag: "gemma4:e4b",
            displayName: "Gemma 4 E4B",
            summary: "Compact multimodal Gemma 4 supporting screenshots, tools, and fast local reasoning.",
            sizeGB: 6.6, minRAMGB: 12, category: .multimodal,
            tags: ["Vision", "Tools", "Think"],
            supportsTools: true, supportsThinking: true, supportsVision: true
        ),
        CatalogModel(
            tag: "llama3.1:8b",
            displayName: "Llama 3.1 8B",
            summary: "Meta's dependable general & coding model with reliable native function calling.",
            sizeGB: 4.9, minRAMGB: 10, category: .multimodal,
            tags: ["General", "Tools"],
            supportsTools: true, supportsThinking: false, supportsVision: false
        ),

        // Ultra-Fast Lightweight
        CatalogModel(
            tag: "qwen3:4b",
            displayName: "Qwen 3 4B",
            summary: "Snappy 4B local model with tool calling and thinking — ideal for quick questions & edits.",
            sizeGB: 2.5, minRAMGB: 6, category: .lightweight,
            tags: ["Quick", "Tools", "Think"],
            supportsTools: true, supportsThinking: true, supportsVision: false
        ),
        CatalogModel(
            tag: "qwen3.5:4b",
            displayName: "Qwen 3.5 4B",
            summary: "Next-gen compact 4B coding & reasoning model that leaves plenty of RAM headroom.",
            sizeGB: 3.3, minRAMGB: 8, category: .lightweight,
            tags: ["Quick", "Code", "Tools"],
            supportsTools: true, supportsThinking: true, supportsVision: false
        ),
        CatalogModel(
            tag: "qwen2.5-coder:3b",
            displayName: "Qwen 2.5 Coder 3B",
            summary: "Ultra-fast sub-2 GB code assistant for instant snippets, shell commands, and quick fixes.",
            sizeGB: 1.9, minRAMGB: 6, category: .lightweight,
            tags: ["Ultra-Fast", "Code"],
            supportsTools: true, supportsThinking: false, supportsVision: false
        ),
    ]
}

// MARK: - System Specs Helper

enum SystemSpecs {
    static var totalRAMGB: Int {
        Int(round(Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0))
    }

    static var freeDiskGB: Double {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let vals = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let bytes = vals.volumeAvailableCapacityForImportantUsage {
            return Double(bytes) / 1_000_000_000.0
        }
        if let vals = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let bytes = vals.volumeAvailableCapacity {
            return Double(bytes) / 1_000_000_000.0
        }
        return 0
    }
}

// MARK: - Ollama Local Management API

struct PullProgress: Sendable {
    var status: String
    var completed: Int64
    var total: Int64
    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completed) / Double(total)))
    }
}

enum OllamaClient {
    private static func makeSession() -> URLSession {
        let conf = URLSessionConfiguration.ephemeral
        conf.connectionProxyDictionary = [:]
        return URLSession(configuration: conf)
    }

    static func endpoint(_ path: String, baseURL: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + path) else {
            throw ChatIssue.message("Invalid Ollama server URL: \(baseURL)")
        }
        return url
    }

    static func probeEndpoint(_ baseURL: String) async -> Bool {
        guard let url = try? endpoint("/api/tags", baseURL: baseURL) else { return false }
        var req = URLRequest(url: url, timeoutInterval: 1.8)
        req.httpMethod = "GET"
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        guard let (_, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return (200...299).contains(http.statusCode)
    }

    static func discoverLocalEndpoint(preferred: String) async -> String? {
        var candidates: [String] = []
        let clean = preferred.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !clean.isEmpty { candidates.append(clean) }
        for fallback in ["http://127.0.0.1:11434", "http://127.0.0.1:11539"] {
            if !candidates.contains(fallback) { candidates.append(fallback) }
        }
        for url in candidates {
            if await probeEndpoint(url) { return url }
        }
        return nil
    }

    enum LocalOllamaBinary: Sendable {
        case app(URL)
        case cli(URL)
    }

    static func detectOllamaInstallation() -> LocalOllamaBinary? {
        let fm = FileManager.default
        let appPaths = [
            "/Applications/Ollama.app",
            fm.homeDirectoryForCurrentUser.appending(path: "Applications/Ollama.app").path
        ]
        for p in appPaths where fm.fileExists(atPath: p) {
            return .app(URL(fileURLWithPath: p))
        }
        for cli in ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"] where fm.isExecutableFile(atPath: cli) {
            return .cli(URL(fileURLWithPath: cli))
        }
        return nil
    }

    static func launchLocalOllama() -> Bool {
        guard let binary = detectOllamaInstallation() else { return false }
        switch binary {
        case .app(let appURL):
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            return true
        case .cli(let cliURL):
            let proc = Process()
            proc.executableURL = cliURL
            proc.arguments = ["serve"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            return (try? proc.run()) != nil
        }
    }

    static func listInstalled(baseURL: String) async throws -> [InstalledModel] {
        struct TagsResponse: Decodable {
            struct Details: Decodable {
                var parameter_size: String?
                var quantization_level: String?
                var family: String?
                var runner: String?
            }
            struct Entry: Decodable {
                var name: String
                var size: Int64?
                var modified_at: String?
                var details: Details?
                var capabilities: [String]?
            }
            var models: [Entry]?
        }

        let url = try endpoint("/api/tags", baseURL: baseURL)
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "GET"
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ChatIssue.message("Ollama server returned HTTP \(http.statusCode).")
        }
        let decoded = try JSONDecoder().decode(TagsResponse.self, from: data)
        let entries = decoded.models ?? []

        // Hydrate missing capabilities/parameter_size via /api/show when needed
        var results: [InstalledModel] = []
        for entry in entries {
            var caps = Set(entry.capabilities ?? [])
            var paramSize = entry.details?.parameter_size ?? ""
            var quant = entry.details?.quantization_level ?? ""
            var family = entry.details?.family ?? ""
            var runner = entry.details?.runner ?? ""
            var ctxLen: Int? = nil

            if caps.isEmpty || paramSize.isEmpty {
                if let show = try? await inspectModel(entry.name, baseURL: baseURL, session: session) {
                    if caps.isEmpty { caps = show.capabilities }
                    if paramSize.isEmpty { paramSize = show.parameterSize }
                    if quant.isEmpty { quant = show.quantization }
                    if family.isEmpty { family = show.family }
                    if runner.isEmpty { runner = show.runner }
                    ctxLen = show.contextLength
                }
            }
            if caps.isEmpty {
                caps = inferCapabilities(for: entry.name)
            }
            results.append(InstalledModel(
                name: entry.name,
                sizeBytes: entry.size ?? 0,
                parameterSize: paramSize,
                quantization: quant,
                family: family,
                runner: runner,
                capabilities: caps,
                contextLength: ctxLen,
                modifiedAt: entry.modified_at
            ))
        }
        return results.sorted { a, b in
            func rank(_ n: String) -> Int {
                let l = n.lowercased()
                if l.hasPrefix("qwen3.5") { return 0 }
                if l.hasPrefix("qwen2.5-coder") { return 1 }
                if l == "gemma4:12b" { return 2 }
                if l.hasPrefix("deepseek-r1") { return 3 }
                if l.hasPrefix("qwen3:4b") { return 4 }
                return 5
            }
            let ra = rank(a.name), rb = rank(b.name)
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private struct ShowInfo {
        var capabilities: Set<String>
        var parameterSize: String
        var quantization: String
        var family: String
        var runner: String
        var contextLength: Int?
    }

    private static func inspectModel(_ name: String, baseURL: String, session: URLSession) async throws -> ShowInfo {
        let url = try endpoint("/api/show", baseURL: baseURL)
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": name])
        let (data, _) = try await session.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ShowInfo(capabilities: [], parameterSize: "", quantization: "", family: "", runner: "", contextLength: nil)
        }
        let caps = Set((obj["capabilities"] as? [String]) ?? [])
        let details = obj["details"] as? [String: Any] ?? [:]
        let modelInfo = obj["model_info"] as? [String: Any] ?? [:]
        var ctxLen: Int? = nil
        for (k, v) in modelInfo where k.hasSuffix(".context_length") {
            if let n = v as? Int { ctxLen = n; break }
        }
        return ShowInfo(
            capabilities: caps,
            parameterSize: details["parameter_size"] as? String ?? "",
            quantization: details["quantization_level"] as? String ?? "",
            family: details["family"] as? String ?? "",
            runner: details["runner"] as? String ?? "",
            contextLength: ctxLen
        )
    }

    static func inferCapabilities(for modelName: String) -> Set<String> {
        if let cat = CatalogModel.all.first(where: { $0.tag == modelName }) {
            var s: Set<String> = ["completion"]
            if cat.supportsTools { s.insert("tools") }
            if cat.supportsThinking { s.insert("thinking") }
            if cat.supportsVision { s.insert("vision") }
            return s
        }
        let lower = modelName.lowercased()
        var s: Set<String> = ["completion"]
        if lower.contains("qwen3") || lower.contains("gemma4") || lower.contains("deepseek-r1") {
            s.insert("thinking")
        }
        if lower.contains("qwen") || lower.contains("gemma4") || lower.contains("llama3.1") || lower.contains("llama3.2") || lower.contains("devstral") || lower.contains("mistral") {
            s.insert("tools")
        }
        if lower.contains("gemma4") || lower.contains("llava") || lower.contains("vision") || lower.contains("minicpm-v") {
            s.insert("vision")
        }
        return s
    }

    static func listRunning(baseURL: String) async -> [RunningModel] {
        struct PSResponse: Decodable {
            struct Entry: Decodable {
                var name: String
                var size_vram: Int64?
                var context_length: Int?
            }
            var models: [Entry]?
        }
        guard let url = try? endpoint("/api/ps", baseURL: baseURL) else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 4)
        req.httpMethod = "GET"
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        guard let (data, _) = try? await session.data(for: req),
              let decoded = try? JSONDecoder().decode(PSResponse.self, from: data) else {
            return []
        }
        return (decoded.models ?? []).map {
            RunningModel(name: $0.name, sizeVRAM: $0.size_vram ?? 0, contextLength: $0.context_length)
        }
    }

    static func pullModel(
        _ name: String,
        baseURL: String,
        onProgress: @MainActor (PullProgress) -> Void
    ) async throws {
        struct PullLine: Decodable {
            var status: String?
            var completed: Int64?
            var total: Int64?
            var error: String?
        }
        let url = try endpoint("/api/pull", baseURL: baseURL)
        var req = URLRequest(url: url, timeoutInterval: 3600)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "stream": true])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (bytes, resp) = try await session.bytes(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ChatIssue.message("Failed to download \(name) (HTTP \(http.statusCode)).")
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard !line.isEmpty, let decoded = try? JSONDecoder().decode(PullLine.self, from: Data(line.utf8)) else {
                continue
            }
            if let error = decoded.error {
                throw ChatIssue.message(error)
            }
            await onProgress(PullProgress(
                status: decoded.status ?? "Downloading…",
                completed: decoded.completed ?? 0,
                total: decoded.total ?? 0
            ))
        }
    }

    static func deleteModel(_ name: String, baseURL: String) async throws {
        let url = try endpoint("/api/delete", baseURL: baseURL)
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "DELETE"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": name])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (_, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ChatIssue.message("Could not remove \(name) (HTTP \(http.statusCode)).")
        }
    }
}
