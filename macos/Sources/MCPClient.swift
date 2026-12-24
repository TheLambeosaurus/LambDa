import Foundation

// MARK: - Local stdio Model Context Protocol (MCP) Client (JSON-RPC 2.0)

struct MCPServerConfig: Codable, Identifiable, Equatable, Sendable {
    var id: String { name }
    var name: String
    var command: String
    var args: [String]
    var env: [String: String]?
    var enabled: Bool = true
}

struct MCPToolDescriptor: Identifiable, Hashable, Sendable {
    var id: String { namespacedName }
    var serverName: String
    var toolName: String
    var description: String
    var inputSchemaJSON: String

    var namespacedName: String {
        let safeServer = serverName.replacingOccurrences(of: "[^a-zA-Z0-9_]", with: "_", options: .regularExpression)
        let safeTool = toolName.replacingOccurrences(of: "[^a-zA-Z0-9_]", with: "_", options: .regularExpression)
        return "mcp__\(safeServer)__\(safeTool)"
    }

    var ollamaSchema: [String: Any] {
        let params: [String: Any]
        if let d = inputSchemaJSON.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            params = parsed
        } else {
            params = ["type": "object", "properties": [:]]
        }
        return [
            "type": "function",
            "function": [
                "name": namespacedName,
                "description": "[MCP: \(serverName)] \(description)",
                "parameters": params
            ]
        ]
    }
}

struct MCPServerStatus: Identifiable, Sendable {
    var id: String { name }
    var name: String
    var connected: Bool
    var toolCount: Int
    var error: String?
}

/// Manages a single JSON-RPC 2.0 newline-delimited stdio MCP server subprocess.
final class MCPStdioSession: @unchecked Sendable {
    let config: MCPServerConfig
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var recentStderr = ""
    private var nextID: Int = 1
    private var readBuffer = Data()
    private let lock = NSLock()
    private let stderrLock = NSLock()

    init(config: MCPServerConfig) {
        self.config = config
    }

    deinit {
        disconnect()
    }

    func connect() throws -> [MCPToolDescriptor] {
        disconnect()
        let proc = Process()
        let (execPath, execArgs) = resolveExecutable(config.command, args: config.args)
        proc.executableURL = URL(fileURLWithPath: execPath)
        proc.arguments = execArgs

        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        if !basePath.contains("/opt/homebrew/bin") {
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + basePath
        }
        if let extra = config.env {
            for (k, v) in extra { env[k] = v }
        }
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        // Continuously drain stderr so noisy MCP servers never deadlock on a full 64KB OS pipe buffer
        let errReader = errPipe.fileHandleForReading
        errReader.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let s = String(data: chunk, encoding: .utf8), let self {
                self.stderrLock.lock()
                let updated = (self.recentStderr + s)
                self.recentStderr = updated.count > 2000 ? String(updated.suffix(2000)) : updated
                self.stderrLock.unlock()
            }
        }

        try proc.run()
        self.process = proc
        self.stdinHandle = inPipe.fileHandleForWriting
        self.stdoutHandle = outPipe.fileHandleForReading
        self.stderrHandle = errReader

        // 1. JSON-RPC initialize
        let initResp = try sendRequest(method: "initialize", params: [
            "protocolVersion": "2024-11-05",
            "capabilities": [:],
            "clientInfo": ["name": "LambDa", "version": AppUpdater.currentVersion]
        ], timeout: 10)
        if let err = initResp["error"] as? [String: Any], let msg = err["message"] as? String {
            throw ChatIssue.message("MCP initialize error: \(msg)")
        }

        // 2. notifications/initialized
        try sendNotification(method: "notifications/initialized", params: [:])

        // 3. tools/list
        let listResp = try sendRequest(method: "tools/list", params: [:], timeout: 10)
        guard let result = listResp["result"] as? [String: Any],
              let toolsArr = result["tools"] as? [[String: Any]] else {
            return []
        }

        var descriptors: [MCPToolDescriptor] = []
        for t in toolsArr {
            guard let tName = t["name"] as? String else { continue }
            let desc = (t["description"] as? String) ?? ""
            let schemaObj = t["inputSchema"] ?? ["type": "object", "properties": [:]]
            let schemaData = try? JSONSerialization.data(withJSONObject: schemaObj)
            let schemaJSON = schemaData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            descriptors.append(MCPToolDescriptor(
                serverName: config.name,
                toolName: tName,
                description: desc,
                inputSchemaJSON: schemaJSON
            ))
        }
        return descriptors
    }

    func callTool(name: String, arguments: [String: Any], timeout: TimeInterval = 30) throws -> String {
        let resp = try sendRequest(method: "tools/call", params: [
            "name": name,
            "arguments": arguments
        ], timeout: timeout)

        if let err = resp["error"] as? [String: Any], let msg = err["message"] as? String {
            throw ChatIssue.message("MCP tool error: \(msg)")
        }
        guard let result = resp["result"] as? [String: Any] else {
            return "(empty MCP response)"
        }
        if let content = result["content"] as? [[String: Any]] {
            let texts = content.compactMap { item -> String? in
                if let t = item["text"] as? String { return t }
                if let d = try? JSONSerialization.data(withJSONObject: item),
                   let s = String(data: d, encoding: .utf8) { return s }
                return nil
            }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "(done)"
    }

    func disconnect() {
        lock.lock()
        defer { lock.unlock() }
        stderrHandle?.readabilityHandler = nil
        try? stderrHandle?.close()
        stderrHandle = nil
        stderrLock.lock()
        recentStderr = ""
        stderrLock.unlock()
        try? stdinHandle?.close()
        stdinHandle = nil
        stdoutHandle = nil
        if let p = process, p.isRunning {
            p.terminate()
        }
        process = nil
        readBuffer = Data()
    }

    private func resolveExecutable(_ cmd: String, args: [String]) -> (String, [String]) {
        if cmd.hasPrefix("/") { return (cmd, args) }
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            let candidate = dir + "/" + cmd
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return (candidate, args)
            }
        }
        return ("/usr/bin/env", [cmd] + args)
    }

    private func sendNotification(method: String, params: [String: Any]) throws {
        lock.lock()
        defer { lock.unlock() }
        let payload: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: payload)
        var line = data
        line.append(0x0A)
        try stdinHandle?.write(contentsOf: line)
    }

    private func sendRequest(method: String, params: [String: Any], timeout: TimeInterval) throws -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }

        guard let stdin = stdinHandle, let stdout = stdoutHandle else {
            throw ChatIssue.message("MCP server '\(config.name)' is not connected.")
        }

        let reqID = nextID
        nextID += 1
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": reqID,
            "method": method,
            "params": params
        ]
        var wire = try JSONSerialization.data(withJSONObject: payload)
        wire.append(0x0A)
        try stdin.write(contentsOf: wire)

        let fd = stdout.fileDescriptor
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if let parsed = popLineJSON() {
                if let respID = parsed["id"] as? Int, respID == reqID {
                    return parsed
                }
                // Ignore asynchronous server notifications while waiting for our response id
                continue
            }

            let remainingMS = max(50, Int32(deadline.timeIntervalSinceNow * 1000))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, min(remainingMS, 500))
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                var chunk = [UInt8](repeating: 0, count: 8192)
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n <= 0 {
                    throw ChatIssue.message("MCP server '\(config.name)' closed stdout unexpectedly.")
                }
                readBuffer.append(contentsOf: chunk.prefix(n))
            } else if ready < 0 && errno != EINTR {
                throw ChatIssue.message("Error reading from MCP server '\(config.name)'.")
            } else if let p = process, !p.isRunning {
                throw ChatIssue.message("MCP server '\(config.name)' exited (code \(p.terminationStatus)).")
            }
        }
        throw ChatIssue.message("MCP server '\(config.name)' timed out after \(Int(timeout))s.")
    }

    private func popLineJSON() -> [String: Any]? {
        while let nl = readBuffer.firstIndex(of: 0x0A) {
            let lineData = readBuffer.subdata(in: readBuffer.startIndex..<nl)
            readBuffer.removeSubrange(readBuffer.startIndex...nl)
            guard !lineData.isEmpty else { continue }
            if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] {
                return obj
            }
        }
        return nil
    }
}

// MARK: - MCP Configuration Store & Live Manager

enum MCPConfigStore {
    static var configURL: URL {
        dataFolder.appending(path: "mcp-servers.json")
    }

    struct RawFile: Codable {
        struct Entry: Codable {
            var command: String
            var args: [String]?
            var env: [String: String]?
            var enabled: Bool?
        }
        var mcpServers: [String: Entry]
    }

    static func load() -> [MCPServerConfig] {
        guard let data = try? Data(contentsOf: configURL),
              let decoded = try? JSONDecoder().decode(RawFile.self, from: data) else {
            return []
        }
        return decoded.mcpServers.map { name, entry in
            MCPServerConfig(
                name: name,
                command: entry.command,
                args: entry.args ?? [],
                env: entry.env,
                enabled: entry.enabled ?? true
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func save(_ servers: [MCPServerConfig]) throws {
        try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var dict: [String: RawFile.Entry] = [:]
        for s in servers {
            dict[s.name] = RawFile.Entry(command: s.command, args: s.args, env: s.env, enabled: s.enabled)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(RawFile(mcpServers: dict)).write(to: configURL, options: .atomic)
    }
}

final class MCPHub: @unchecked Sendable {
    private let hubLock = NSLock()
    private var sessions: [String: MCPStdioSession] = [:]
    private(set) var tools: [MCPToolDescriptor] = []
    private(set) var statuses: [MCPServerStatus] = []

    func reload(configs: [MCPServerConfig]) -> (tools: [MCPToolDescriptor], statuses: [MCPServerStatus]) {
        disconnectAll()
        var newSessions: [String: MCPStdioSession] = [:]
        var discoveredTools: [MCPToolDescriptor] = []
        var serverStatuses: [MCPServerStatus] = []

        for cfg in configs where cfg.enabled {
            let session = MCPStdioSession(config: cfg)
            do {
                let serverTools = try session.connect()
                newSessions[cfg.name] = session
                discoveredTools.append(contentsOf: serverTools)
                serverStatuses.append(MCPServerStatus(name: cfg.name, connected: true, toolCount: serverTools.count, error: nil))
            } catch {
                session.disconnect()
                serverStatuses.append(MCPServerStatus(name: cfg.name, connected: false, toolCount: 0, error: error.localizedDescription))
            }
        }
        hubLock.lock()
        self.sessions = newSessions
        self.tools = discoveredTools
        self.statuses = serverStatuses
        hubLock.unlock()
        return (discoveredTools, serverStatuses)
    }

    func toolDescriptor(forNamespaced name: String) -> MCPToolDescriptor? {
        hubLock.lock()
        defer { hubLock.unlock() }
        return tools.first { $0.namespacedName == name }
    }

    func invoke(namespacedName: String, arguments: [String: Any]) throws -> String {
        hubLock.lock()
        let desc = tools.first { $0.namespacedName == namespacedName }
        let session = desc.flatMap { sessions[$0.serverName] }
        hubLock.unlock()
        guard let desc, let session else {
            throw ChatIssue.message("MCP tool '\(namespacedName)' is not connected.")
        }
        return try session.callTool(name: desc.toolName, arguments: arguments)
    }

    func disconnectAll() {
        hubLock.lock()
        let oldSessions = Array(sessions.values)
        sessions.removeAll()
        tools = []
        statuses = []
        hubLock.unlock()
        for s in oldSessions { s.disconnect() }
    }
}
