import Foundation

// MARK: - Unified Diff Generator

struct DiffResult: Sendable {
    var unifiedDiff: String
    var addedLines: Int
    var removedLines: Int
}

enum UnifiedDiff {
    static func compute(old: String, new: String, path: String, context: Int = 3) -> DiffResult {
        let oldLines = old.isEmpty ? [] : old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let newLines = new.isEmpty ? [] : new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        enum Op {
            case equal(String, Int, Int)
            case delete(String, Int)
            case insert(String, Int)
        }

        // Guard very large files from O(N*M) LCS explosion
        if oldLines.count * newLines.count > 400_000 {
            var out = ["--- a/\(path)", "+++ b/\(path)", "@@ -1,\(oldLines.count) +1,\(newLines.count) @@"]
            for l in oldLines.prefix(200) { out.append("-\(l)") }
            if oldLines.count > 200 { out.append("-... (\(oldLines.count - 200) more lines)") }
            for l in newLines.prefix(200) { out.append("+\(l)") }
            if newLines.count > 200 { out.append("+... (\(newLines.count - 200) more lines)") }
            return DiffResult(unifiedDiff: out.joined(separator: "\n"), addedLines: newLines.count, removedLines: oldLines.count)
        }

        // Standard LCS DP table
        let m = oldLines.count
        let n = newLines.count
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if oldLines[i] == newLines[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        var ops: [Op] = []
        var i = 0, j = 0
        var added = 0, removed = 0
        while i < m && j < n {
            if oldLines[i] == newLines[j] {
                ops.append(.equal(oldLines[i], i + 1, j + 1))
                i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                ops.append(.delete(oldLines[i], i + 1))
                removed += 1
                i += 1
            } else {
                ops.append(.insert(newLines[j], j + 1))
                added += 1
                j += 1
            }
        }
        while i < m {
            ops.append(.delete(oldLines[i], i + 1))
            removed += 1
            i += 1
        }
        while j < n {
            ops.append(.insert(newLines[j], j + 1))
            added += 1
            j += 1
        }

        if added == 0 && removed == 0 {
            return DiffResult(unifiedDiff: "No changes in \(path).", addedLines: 0, removedLines: 0)
        }

        // Group changed indices into hunks with context lines
        var changeIndices: [Int] = []
        for (idx, op) in ops.enumerated() {
            switch op {
            case .equal: break
            case .delete, .insert: changeIndices.append(idx)
            }
        }

        var hunkRanges: [ClosedRange<Int>] = []
        for idx in changeIndices {
            let start = max(0, idx - context)
            let end = min(ops.count - 1, idx + context)
            if let last = hunkRanges.last, start <= last.upperBound + 1 {
                hunkRanges[hunkRanges.count - 1] = last.lowerBound...max(last.upperBound, end)
            } else {
                hunkRanges.append(start...end)
            }
        }

        var out = ["--- a/\(path)", "+++ b/\(path)"]
        for range in hunkRanges {
            var oldStart = Int.max, oldCount = 0
            var newStart = Int.max, newCount = 0
            var body: [String] = []
            for k in range {
                switch ops[k] {
                case .equal(let line, let o, let nw):
                    oldStart = min(oldStart, o); newStart = min(newStart, nw)
                    oldCount += 1; newCount += 1
                    body.append(" \(line)")
                case .delete(let line, let o):
                    oldStart = min(oldStart, o)
                    oldCount += 1
                    body.append("-\(line)")
                case .insert(let line, let nw):
                    newStart = min(newStart, nw)
                    newCount += 1
                    body.append("+\(line)")
                }
            }
            if oldStart == Int.max { oldStart = 0 }
            if newStart == Int.max { newStart = 0 }
            out.append("@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@")
            out.append(contentsOf: body)
        }

        return DiffResult(unifiedDiff: out.joined(separator: "\n"), addedLines: added, removedLines: removed)
    }
}

// MARK: - Workspace File Tree & Git Inspector

struct WorkspaceFileEntry: Identifiable, Hashable, Sendable {
    var id: String { relativePath }
    var relativePath: String
    var name: String
    var isDirectory: Bool
    var sizeBytes: Int
    var language: String {
        WorkspaceTools.languageForPath(relativePath)
    }
}

struct GitFileChange: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var statusCode: String
    var diff: String
    var added: Int
    var removed: Int

    var statusLabel: String {
        let trimmed = statusCode.trimmingCharacters(in: .whitespaces)
        switch trimmed {
        case "M", "MM", "AM": return "Modified"
        case "A": return "Added"
        case "D": return "Deleted"
        case "R": return "Renamed"
        case "??": return "Untracked"
        default: return trimmed.isEmpty ? "Changed" : trimmed
        }
    }
}

struct ProjectRulesFile: Equatable, Sendable {
    var filename: String
    var content: String
}

struct CodeRunResult: Equatable, Sendable {
    var language: String
    var output: String
    var exitCode: Int
    var durationSeconds: Double
}

// MARK: - Sandboxed Coding Agent Tools

struct PreparedToolExecution: Sendable {
    var activity: ToolActivity
    var requiresApproval: Bool
    var targetURL: URL?
    var pendingNewContent: String?
    var pendingCommand: String?
}

enum WorkspaceTools {
    static let ignoredNames: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", ".build", "DerivedData",
        "__pycache__", ".pytest_cache", ".mypy_cache", ".venv", "venv",
        "Pods", "build", "dist", ".next", ".turbo", ".cache", "target", ".DS_Store"
    ]

    static let ollamaToolSchemas: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "list_files",
                "description": "List files and folders inside the workspace directory. Use this to orient yourself in a codebase.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Optional relative directory path (defaults to workspace root '.')"],
                        "max_depth": ["type": "integer", "description": "Maximum folder depth to traverse (default 3, max 6)"]
                    ],
                    "required": []
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "read_file",
                "description": "Read a text/code file inside the workspace with line numbers. Always read a file before editing it.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace"],
                        "start_line": ["type": "integer", "description": "Optional 1-indexed start line"],
                        "end_line": ["type": "integer", "description": "Optional 1-indexed end line"]
                    ],
                    "required": ["path"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "search_code",
                "description": "Search for a text or regex pattern across files in the workspace and return matching file paths and line numbers.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Text or regular expression to search for"],
                        "path": ["type": "string", "description": "Optional relative subfolder or file to restrict search"],
                        "file_extension": ["type": "string", "description": "Optional file extension filter without dot, e.g. 'swift' or 'py'"]
                    ],
                    "required": ["query"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "edit_file",
                "description": "Make a targeted edit to an existing workspace file by replacing an exact snippet with new text. Include enough surrounding context so old_text matches uniquely.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace"],
                        "old_text": ["type": "string", "description": "Exact existing text to replace"],
                        "new_text": ["type": "string", "description": "Replacement text"],
                        "replace_all": ["type": "boolean", "description": "Replace every occurrence if true (default false)"]
                    ],
                    "required": ["path", "old_text", "new_text"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "write_file",
                "description": "Create a new file or completely replace an existing file in the workspace.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace"],
                        "content": ["type": "string", "description": "Complete file contents"]
                    ],
                    "required": ["path", "content"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "find_symbol",
                "description": "Search the workspace symbol index for class, struct, enum, protocol, or function definitions by name and return exact file paths and line numbers.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Symbol name or partial name to locate (e.g. 'Desk', 'streamTurn', 'UnifiedDiff')"]
                    ],
                    "required": ["query"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "run_command",
                "description": "Run a shell command inside the workspace folder (e.g. build, test, lint, git status, git diff). Commands require user approval.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "command": ["type": "string", "description": "Shell command to run in the workspace directory"]
                    ],
                    "required": ["command"]
                ]
            ]
        ]
    ]

    static let webToolSchemas: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "web_search",
                "description": "Search the public internet (Stack Overflow, Wikipedia, MDN, GitHub, Hacker News, and News) to look up documentation, error fixes, API references, or current facts. Privacy rule: keep queries short and generic — NEVER put private code, secrets, API keys, or personal details in a search query.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Short, clean public search query (e.g. 'SwiftUI ViewThatFits animation' or 'Python asyncio TaskGroup example')"]
                    ],
                    "required": ["query"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "fetch_url",
                "description": "Fetch and read the text content of a specific public https:// documentation page, article, or raw file URL.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "Public https:// URL to read"]
                    ],
                    "required": ["url"]
                ]
            ]
        ]
    ]

    static func resolveSafePath(_ rawPath: String, root: URL) throws -> URL {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let cleaned = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == "./" {
            return canonicalRoot
        }
        let candidate: URL
        if cleaned.hasPrefix("/") {
            candidate = URL(fileURLWithPath: cleaned).standardizedFileURL
        } else {
            candidate = canonicalRoot.appendingPathComponent(cleaned).standardizedFileURL
        }

        let fm = FileManager.default
        let rootPath = canonicalRoot.path.hasSuffix("/") ? String(canonicalRoot.path.dropLast()) : canonicalRoot.path
        func isInsideRoot(_ path: String) -> Bool {
            path == rootPath || path.hasPrefix(rootPath + "/")
        }

        // Iteratively resolve symlinks (including multi-hop chains and broken symlinks) up to 16 hops
        var current = candidate
        var hops = 0
        while hops < 16 {
            var checkURL = current
            var trailing: [String] = []
            var followedSymlink = false

            while true {
                if let dest = try? fm.destinationOfSymbolicLink(atPath: checkURL.path) {
                    hops += 1
                    var targetURL: URL
                    if dest.hasPrefix("/") {
                        targetURL = URL(fileURLWithPath: dest).standardizedFileURL
                    } else {
                        targetURL = checkURL.deletingLastPathComponent().appendingPathComponent(dest).standardizedFileURL
                    }
                    for comp in trailing { targetURL.appendPathComponent(comp) }
                    current = targetURL.standardizedFileURL
                    followedSymlink = true
                    break
                }
                let parent = checkURL.deletingLastPathComponent()
                if parent.path == checkURL.path || checkURL.path == rootPath { break }
                trailing.insert(checkURL.lastPathComponent, at: 0)
                checkURL = parent
            }

            if !followedSymlink {
                break
            }
        }
        if hops >= 16 {
            throw ChatIssue.message("Access denied: symlink loop detected for '\(rawPath)'.")
        }

        // Resolve any existing canonical prefix (e.g. /var -> /private/var) while preserving non-existent trailing segments
        var existingPrefix = current
        var missingTail: [String] = []
        while !fm.fileExists(atPath: existingPrefix.path) {
            let parent = existingPrefix.deletingLastPathComponent()
            if parent.path == existingPrefix.path { break }
            missingTail.insert(existingPrefix.lastPathComponent, at: 0)
            existingPrefix = parent
        }
        var resolved = existingPrefix.resolvingSymlinksInPath()
        for comp in missingTail {
            resolved.appendPathComponent(comp)
        }
        resolved = resolved.standardizedFileURL

        if !isInsideRoot(resolved.path) {
            throw ChatIssue.message("Access denied: path '\(rawPath)' is outside the selected workspace.")
        }
        return resolved
    }

    static func relativePath(of url: URL, root: URL) -> String {
        let r = root.standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        if p == r { return "." }
        if p.hasPrefix(r + "/") {
            return String(p.dropFirst(r.count + 1))
        }
        return url.lastPathComponent
    }

    static func languageForPath(_ path: String) -> String {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "swift": return "swift"
        case "py": return "python"
        case "js", "mjs", "cjs": return "javascript"
        case "ts", "mts": return "typescript"
        case "tsx": return "tsx"
        case "jsx": return "jsx"
        case "c", "h": return "c"
        case "cc", "cpp", "cxx", "hpp": return "cpp"
        case "rs": return "rust"
        case "go": return "go"
        case "kt", "kts": return "kotlin"
        case "java": return "java"
        case "rb": return "ruby"
        case "sh", "zsh", "bash": return "bash"
        case "json": return "json"
        case "yaml", "yml": return "yaml"
        case "toml": return "toml"
        case "md", "markdown": return "markdown"
        case "html", "htm": return "html"
        case "css", "scss": return "css"
        case "xml", "plist", "svg": return "xml"
        case "sql": return "sql"
        case "diff", "patch": return "diff"
        default: return ext
        }
    }

    // MARK: - Tool Preparation & Execution

    static func prepareToolCall(
        id: String,
        name: String,
        arguments: [String: Any],
        workspaceRoot: URL,
        autoApproveEdits: Bool
    ) -> PreparedToolExecution {
        let argsData = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys])
        let argsJSON = argsData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

        switch name {
        case "list_files":
            let path = (arguments["path"] as? String) ?? "."
            let depth = min(6, max(1, (arguments["max_depth"] as? Int) ?? 3))
            let activity = ToolActivity(
                id: id, name: name,
                summary: "List files in \(path == "." ? workspaceRoot.lastPathComponent : path)",
                argumentsJSON: argsJSON, status: .running, filePath: path
            )
            let output = executeListFiles(path: path, maxDepth: depth, root: workspaceRoot)
            var done = activity
            done.output = output.text
            done.status = output.ok ? .completed : .failed
            return PreparedToolExecution(activity: done, requiresApproval: false)

        case "read_file":
            let path = (arguments["path"] as? String) ?? ""
            let startLine = arguments["start_line"] as? Int
            let endLine = arguments["end_line"] as? Int
            let rangeDesc: String
            if let s = startLine, let e = endLine { rangeDesc = ":\(s)-\(e)" }
            else if let s = startLine { rangeDesc = ":\(s)+" }
            else { rangeDesc = "" }
            var activity = ToolActivity(
                id: id, name: name,
                summary: "Read \(path)\(rangeDesc)",
                argumentsJSON: argsJSON, status: .running, filePath: path
            )
            let result = executeReadFile(path: path, startLine: startLine, endLine: endLine, root: workspaceRoot)
            activity.output = result.text
            activity.status = result.ok ? .completed : .failed
            return PreparedToolExecution(activity: activity, requiresApproval: false)

        case "search_code":
            let query = (arguments["query"] as? String) ?? ""
            let path = (arguments["path"] as? String) ?? "."
            let ext = arguments["file_extension"] as? String
            var activity = ToolActivity(
                id: id, name: name,
                summary: "Search \"\(query.prefix(40))\"",
                argumentsJSON: argsJSON, status: .running, filePath: path
            )
            let result = executeSearchCode(query: query, path: path, fileExtension: ext, root: workspaceRoot)
            activity.output = result.text
            activity.status = result.ok ? .completed : .failed
            return PreparedToolExecution(activity: activity, requiresApproval: false)

        case "edit_file":
            let path = (arguments["path"] as? String) ?? ""
            let oldText = (arguments["old_text"] as? String) ?? ""
            let newText = (arguments["new_text"] as? String) ?? ""
            let replaceAll = (arguments["replace_all"] as? Bool) ?? false

            do {
                let target = try resolveSafePath(path, root: workspaceRoot)
                let rel = relativePath(of: target, root: workspaceRoot)
                guard FileManager.default.fileExists(atPath: target.path) else {
                    throw ChatIssue.message("File not found: \(rel)")
                }
                let current = try String(contentsOf: target, encoding: .utf8)
                guard !oldText.isEmpty else {
                    throw ChatIssue.message("old_text must not be empty.")
                }
                let occurrences = countOccurrences(of: oldText, in: current)
                if occurrences == 0 {
                    throw ChatIssue.message("old_text was not found in \(rel). Read the file first and match whitespace exactly.")
                }
                if occurrences > 1 && !replaceAll {
                    throw ChatIssue.message("old_text matched \(occurrences) places in \(rel). Provide more surrounding lines or set replace_all=true.")
                }
                let updated: String
                if replaceAll {
                    updated = current.replacingOccurrences(of: oldText, with: newText)
                } else if let r = current.range(of: oldText) {
                    var copy = current
                    copy.replaceSubrange(r, with: newText)
                    updated = copy
                } else {
                    updated = current
                }
                let diff = UnifiedDiff.compute(old: current, new: updated, path: rel)
                let activity = ToolActivity(
                    id: id, name: name,
                    summary: "Edit \(rel) (+\(diff.addedLines) -\(diff.removedLines))",
                    argumentsJSON: argsJSON,
                    output: diff.unifiedDiff,
                    status: autoApproveEdits ? .running : .pendingApproval,
                    filePath: rel,
                    unifiedDiff: diff.unifiedDiff,
                    oldContent: current,
                    newContent: updated,
                    addedLines: diff.addedLines,
                    removedLines: diff.removedLines
                )
                return PreparedToolExecution(
                    activity: activity,
                    requiresApproval: !autoApproveEdits,
                    targetURL: target,
                    pendingNewContent: updated
                )
            } catch {
                let failed = ToolActivity(
                    id: id, name: name,
                    summary: "Edit \(path)",
                    argumentsJSON: argsJSON,
                    output: "Error: \(error.localizedDescription)",
                    status: .failed,
                    filePath: path
                )
                return PreparedToolExecution(activity: failed, requiresApproval: false)
            }

        case "write_file":
            let path = (arguments["path"] as? String) ?? ""
            let content = (arguments["content"] as? String) ?? ""
            do {
                let target = try resolveSafePath(path, root: workspaceRoot)
                let rel = relativePath(of: target, root: workspaceRoot)
                let oldContent = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
                let existed = FileManager.default.fileExists(atPath: target.path)
                let diff = UnifiedDiff.compute(old: oldContent, new: content, path: rel)
                let verb = existed ? "Overwrite" : "Create"
                let activity = ToolActivity(
                    id: id, name: name,
                    summary: "\(verb) \(rel) (+\(diff.addedLines) -\(diff.removedLines))",
                    argumentsJSON: argsJSON,
                    output: diff.unifiedDiff,
                    status: autoApproveEdits ? .running : .pendingApproval,
                    filePath: rel,
                    unifiedDiff: diff.unifiedDiff,
                    oldContent: existed ? oldContent : nil,
                    newContent: content,
                    addedLines: diff.addedLines,
                    removedLines: diff.removedLines
                )
                return PreparedToolExecution(
                    activity: activity,
                    requiresApproval: !autoApproveEdits,
                    targetURL: target,
                    pendingNewContent: content
                )
            } catch {
                let failed = ToolActivity(
                    id: id, name: name,
                    summary: "Write \(path)",
                    argumentsJSON: argsJSON,
                    output: "Error: \(error.localizedDescription)",
                    status: .failed,
                    filePath: path
                )
                return PreparedToolExecution(activity: failed, requiresApproval: false)
            }

        case "run_command":
            let cmd = ((arguments["command"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cmd.isEmpty else {
                let failed = ToolActivity(
                    id: id, name: name, summary: "Run command",
                    argumentsJSON: argsJSON, output: "Error: Empty command.", status: .failed
                )
                return PreparedToolExecution(activity: failed, requiresApproval: false)
            }
            let activity = ToolActivity(
                id: id, name: name,
                summary: "Run `\(cmd.prefix(56))`",
                argumentsJSON: argsJSON,
                output: "",
                status: .pendingApproval
            )
            return PreparedToolExecution(
                activity: activity,
                requiresApproval: true,
                pendingCommand: cmd
            )

        default:
            let failed = ToolActivity(
                id: id, name: name,
                summary: "Unknown tool \(name)",
                argumentsJSON: argsJSON,
                output: "Error: Tool '\(name)' is not available.",
                status: .failed
            )
            return PreparedToolExecution(activity: failed, requiresApproval: false)
        }
    }

    static func commitFileWrite(targetURL: URL, content: String) throws {
        let dir = targetURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try content.write(to: targetURL, atomically: true, encoding: .utf8)
    }

    static func revertFileEdit(activity: ToolActivity, workspaceRoot: URL) throws {
        guard let rel = activity.filePath else { throw ChatIssue.message("No file path recorded for revert.") }
        let target = try resolveSafePath(rel, root: workspaceRoot)
        if let old = activity.oldContent {
            try old.write(to: target, atomically: true, encoding: .utf8)
        } else {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
        }
    }

    static func runShellCommand(_ command: String, in root: URL, timeoutSeconds: Double = 30) async -> (output: String, exitCode: Int, duration: Double) {
        let start = Date()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
                proc.arguments = ["-lc", command]
                proc.currentDirectoryURL = root
                var env = ProcessInfo.processInfo.environment
                let basePath = env["PATH"] ?? "/usr/bin:/bin"
                if !basePath.contains("/opt/homebrew/bin") {
                    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + basePath
                }
                proc.environment = env

                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe

                let group = DispatchGroup()
                group.enter()
                var collected = Data()
                let readQueue = DispatchQueue(label: "lambda.cmd.read")
                readQueue.async {
                    collected = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                    group.leave()
                }

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: ("Failed to launch command: \(error.localizedDescription)", -1, Date().timeIntervalSince(start)))
                    return
                }

                let deadline = DispatchTime.now() + timeoutSeconds
                let finished = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in finished.signal() }

                var timedOut = false
                if finished.wait(timeout: deadline) == .timedOut {
                    timedOut = true
                    let pid = proc.processIdentifier
                    let k1 = Process()
                    k1.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                    k1.arguments = ["-TERM", "-P", "\(pid)"]
                    try? k1.run()
                    proc.terminate()
                    _ = finished.wait(timeout: .now() + 1.5)
                    if proc.isRunning {
                        let k2 = Process()
                        k2.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                        k2.arguments = ["-KILL", "-P", "\(pid)"]
                        try? k2.run()
                        kill(pid, SIGKILL)
                    }
                }

                _ = group.wait(timeout: .now() + 2.0)
                let duration = Date().timeIntervalSince(start)
                var text = String(data: collected, encoding: .utf8) ?? ""
                if text.utf8.count > 24_000 {
                    let head = String(text.prefix(8000))
                    let tail = String(text.suffix(12000))
                    text = head + "\n\n... [output truncated] ...\n\n" + tail
                }
                if timedOut {
                    text += "\n\n[Command timed out after \(Int(timeoutSeconds))s]"
                }
                let code = timedOut ? 124 : Int(proc.terminationStatus)
                continuation.resume(returning: (text.isEmpty ? "(no output)" : text, code, duration))
            }
        }
    }

    // MARK: - Synchronous Read Helpers

    private static func executeListFiles(path: String, maxDepth: Int, root: URL) -> (ok: Bool, text: String) {
        do {
            let dir = try resolveSafePath(path, root: root)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                return (false, "Error: Not a directory: \(path)")
            }
            var lines: [String] = []
            let limit = 250
            func walk(_ current: URL, depth: Int) {
                guard lines.count < limit, depth <= maxDepth else { return }
                guard let items = try? FileManager.default.contentsOfDirectory(
                    at: current,
                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) else { return }
                let sorted = items.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
                for item in sorted {
                    guard lines.count < limit else { return }
                    let name = item.lastPathComponent
                    if ignoredNames.contains(name) { continue }
                    // Never follow symlinks that point outside the workspace or are broken
                    let isSymlink = (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
                    if isSymlink {
                        guard FileManager.default.fileExists(atPath: item.path),
                              (try? resolveSafePath(item.path, root: root)) != nil else { continue }
                    }
                    let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                    let subIsDir = vals?.isDirectory ?? false
                    let rel = relativePath(of: item, root: root)
                    if subIsDir {
                        lines.append("\(rel)/")
                        if depth < maxDepth { walk(item, depth: depth + 1) }
                    } else {
                        let size = vals?.fileSize ?? 0
                        lines.append("\(rel) (\(formatBytes(size)))")
                    }
                }
            }
            walk(dir, depth: 1)
            if lines.isEmpty { return (true, "(empty directory)") }
            var body = lines.joined(separator: "\n")
            if lines.count >= limit {
                body += "\n... (truncated at \(limit) entries; pass a subfolder path to narrow down)"
            }
            return (true, body)
        } catch {
            return (false, "Error: \(error.localizedDescription)")
        }
    }

    private static func executeReadFile(path: String, startLine: Int?, endLine: Int?, root: URL) -> (ok: Bool, text: String) {
        do {
            let url = try resolveSafePath(path, root: root)
            let rel = relativePath(of: url, root: root)
            let vals = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if vals.isDirectory == true {
                return (false, "Error: '\(rel)' is a directory. Use list_files instead.")
            }
            if let size = vals.fileSize, size > 2_000_000 {
                return (false, "Error: '\(rel)' is \(formatBytes(size)) (too large to read at once).")
            }
            let data = try Data(contentsOf: url)
            if data.prefix(2048).contains(0) {
                return (false, "Error: '\(rel)' appears to be a binary file.")
            }
            guard let text = String(data: data, encoding: .utf8) else {
                return (false, "Error: '\(rel)' is not valid UTF-8 text.")
            }
            let allLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let total = allLines.count
            let start = max(1, startLine ?? 1)
            let defaultEnd = min(total, start + 299)
            let end = min(total, max(start, endLine ?? defaultEnd))
            if start > total {
                return (true, "File \(rel) has only \(total) lines.")
            }
            var out = ["File: \(rel) (lines \(start)-\(end) of \(total))"]
            var chars = 0
            for idx in start...end {
                let formatted = String(format: "%4d | %@", idx, allLines[idx - 1])
                chars += formatted.utf8.count + 1
                if chars > 16_000 {
                    out.append("... (truncated at line \(idx - 1); pass start_line=\(idx) to read more)")
                    break
                }
                out.append(formatted)
            }
            if end < total && chars <= 16_000 {
                out.append("... (\(total - end) more lines; pass start_line=\(end + 1) to continue)")
            }
            return (true, out.joined(separator: "\n"))
        } catch {
            return (false, "Error: \(error.localizedDescription)")
        }
    }

    private static func executeSearchCode(query: String, path: String, fileExtension: String?, root: URL) -> (ok: Bool, text: String) {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (false, "Error: Search query cannot be empty.")
        }
        do {
            let base = try resolveSafePath(path, root: root)
            let regex = try? NSRegularExpression(pattern: query, options: [.caseInsensitive])
            let extFilter = fileExtension?.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            var matches: [String] = []
            let maxMatches = 60
            var filesScanned = 0

            func scanFile(_ fileURL: URL) {
                guard matches.count < maxMatches else { return }
                // Reject symlinks escaping the workspace sandbox or broken symlinks
                guard let safeURL = try? resolveSafePath(fileURL.path, root: root),
                      FileManager.default.fileExists(atPath: safeURL.path) else { return }
                if let extFilter, !extFilter.isEmpty, fileURL.pathExtension.lowercased() != extFilter { return }
                guard let vals = try? safeURL.resourceValues(forKeys: [.fileSizeKey]), (vals.fileSize ?? 0) <= 500_000 else { return }
                guard let data = try? Data(contentsOf: safeURL), !data.prefix(1024).contains(0),
                      let text = String(data: data, encoding: .utf8) else { return }
                filesScanned += 1
                let rel = relativePath(of: fileURL, root: root)
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                for (i, sub) in lines.enumerated() {
                    guard matches.count < maxMatches else { return }
                    let line = String(sub)
                    let hit: Bool
                    if let regex {
                        hit = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
                    } else {
                        hit = line.localizedCaseInsensitiveContains(query)
                    }
                    if hit {
                        let clipped = line.trimmingCharacters(in: .whitespaces)
                        matches.append("\(rel):\(i + 1): \(String(clipped.prefix(160)))")
                    }
                }
            }

            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: base.path, isDirectory: &isDir), !isDir.boolValue {
                scanFile(base)
            } else if let enumerator = FileManager.default.enumerator(
                at: base,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let item as URL in enumerator {
                    guard matches.count < maxMatches, filesScanned < 1500 else { break }
                    let name = item.lastPathComponent
                    let isSubDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if ignoredNames.contains(name) {
                        if isSubDir { enumerator.skipDescendants() }
                        continue
                    }
                    if !isSubDir { scanFile(item) }
                }
            }

            if matches.isEmpty {
                return (true, "No matches for '\(query)' across \(filesScanned) files.")
            }
            var out = matches.joined(separator: "\n")
            if matches.count >= maxMatches {
                out += "\n... (showing first \(maxMatches) matches)"
            }
            return (true, out)
        } catch {
            return (false, "Error: \(error.localizedDescription)")
        }
    }

    // MARK: - Workspace Browser & Git Helpers

    static func listAllFiles(in root: URL, limit: Int = 500) -> [WorkspaceFileEntry] {
        var entries: [WorkspaceFileEntry] = []
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for case let item as URL in enumerator {
            guard entries.count < limit else { break }
            let name = item.lastPathComponent
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
            let isDir = vals?.isDirectory ?? false
            if ignoredNames.contains(name) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            if vals?.isSymbolicLink == true {
                guard FileManager.default.fileExists(atPath: item.path),
                      (try? resolveSafePath(item.path, root: root)) != nil else { continue }
            }
            if !isDir {
                entries.append(WorkspaceFileEntry(
                    relativePath: relativePath(of: item, root: root),
                    name: name,
                    isDirectory: false,
                    sizeBytes: vals?.fileSize ?? 0
                ))
            }
        }
        return entries.sorted { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
    }

    private static func runGitDirect(_ args: [String], in root: URL, timeoutSeconds: Double = 4) async -> (output: String, exitCode: Int) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                proc.arguments = args
                proc.currentDirectoryURL = root
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice

                let group = DispatchGroup()
                group.enter()
                var collected = Data()
                DispatchQueue.global(qos: .utility).async {
                    collected = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                    group.leave()
                }
                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: ("", -1))
                    return
                }
                let sem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in sem.signal() }
                if sem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                    proc.terminate()
                    _ = sem.wait(timeout: .now() + 0.5)
                    if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
                    continuation.resume(returning: ("", 124))
                    return
                }
                _ = group.wait(timeout: .now() + 1.0)
                let text = String(data: collected, encoding: .utf8) ?? ""
                continuation.resume(returning: (text, Int(proc.terminationStatus)))
            }
        }
    }

    static func gitBranch(in root: URL) async -> String? {
        let res = await runGitDirect(["rev-parse", "--abbrev-ref", "HEAD"], in: root, timeoutSeconds: 3)
        guard res.exitCode == 0 else { return nil }
        let branch = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty ? nil : branch
    }

    static func gitChanges(in root: URL) async -> [GitFileChange] {
        let status = await runGitDirect(["status", "--porcelain=v1", "-uall"], in: root, timeoutSeconds: 4)
        guard status.exitCode == 0 else { return [] }
        let lines = status.output.split(separator: "\n").map(String.init)
        var changes: [GitFileChange] = []
        for line in lines.prefix(24) {
            guard line.count >= 4 else { continue }
            let code = String(line.prefix(2))
            var path = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if path.hasPrefix("\"") && path.hasSuffix("\"") {
                path = String(path.dropFirst().dropLast())
            }
            if let arrow = path.range(of: " -> ") {
                path = String(path[arrow.upperBound...])
            }
            let diffText: String
            var added = 0, removed = 0
            if code == "??" {
                if let url = try? resolveSafePath(path, root: root),
                   let data = try? Data(contentsOf: url),
                   !data.prefix(1024).contains(0),
                   let text = String(data: data, encoding: .utf8) {
                    let d = UnifiedDiff.compute(old: "", new: String(text.prefix(12000)), path: path)
                    diffText = d.unifiedDiff; added = d.addedLines; removed = d.removedLines
                } else {
                    diffText = "(new binary or unreadable file)"
                }
            } else {
                var dRes = await runGitDirect(["diff", "HEAD", "--", path], in: root, timeoutSeconds: 3)
                if dRes.exitCode != 0 || dRes.output.isEmpty {
                    dRes = await runGitDirect(["diff", "--", path], in: root, timeoutSeconds: 3)
                }
                diffText = dRes.output.isEmpty ? "(no diff output)" : dRes.output
                for dl in diffText.split(separator: "\n") {
                    if dl.hasPrefix("+") && !dl.hasPrefix("+++") { added += 1 }
                    else if dl.hasPrefix("-") && !dl.hasPrefix("---") { removed += 1 }
                }
            }
            changes.append(GitFileChange(path: path, statusCode: code, diff: diffText, added: added, removed: removed))
        }
        return changes
    }

    private static func countOccurrences(of target: String, in text: String) -> Int {
        var count = 0
        var range = text.startIndex..<text.endIndex
        while let found = text.range(of: target, range: range) {
            count += 1
            range = found.upperBound..<text.endIndex
        }
        return count
    }

    static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1_048_576 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }

    // MARK: - Project Rules Auto-Loader (AGENTS.md / CLAUDE.md / .everydayai.md / GEMINI.md)

    static let ruleFilenames = [
        ".lambda.md",
        "AGENTS.md",
        "CLAUDE.md",
        ".everydayai.md",
        "GEMINI.md",
        ".cursorrules"
    ]

    static func loadProjectRules(in root: URL) -> ProjectRulesFile? {
        for name in ruleFilenames {
            let candidate = root.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: candidate.path),
                  let text = try? String(contentsOf: candidate, encoding: .utf8) else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return ProjectRulesFile(filename: name, content: String(trimmed.prefix(6000)))
            }
        }
        return nil
    }

    // MARK: - Local Code Snippet Runner (Python, Swift, Node/JS, Bash, Ruby)

    static func isRunnableLanguage(_ language: String) -> Bool {
        let l = language.lowercased()
        return ["python", "py", "python3", "swift", "javascript", "js", "node", "bash", "sh", "zsh", "shell", "ruby", "rb"].contains(l)
    }

    static func runCodeSnippet(code: String, language: String, in workspaceRoot: URL?) async -> CodeRunResult {
        let l = language.lowercased()
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "LambDa-run-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let jsUsesESM = code.contains("import ") || code.contains("export ")
        let (ext, cmdPrefix): (String, String) = switch l {
        case "python", "py", "python3": ("py", "python3")
        case "swift": ("swift", "swift")
        case "javascript", "js", "node": (jsUsesESM ? "mjs" : "js", "node")
        case "bash", "sh", "zsh", "shell": ("sh", "/bin/zsh")
        case "ruby", "rb": ("rb", "ruby")
        default: ("txt", "")
        }
        guard !cmdPrefix.isEmpty else {
            return CodeRunResult(language: language, output: "Language '\(language)' cannot be run directly.", exitCode: 1, durationSeconds: 0)
        }

        let scriptFile = tempDir.appending(path: "snippet.\(ext)")
        do {
            try code.write(to: scriptFile, atomically: true, encoding: .utf8)
        } catch {
            return CodeRunResult(language: language, output: "Failed to stage snippet: \(error.localizedDescription)", exitCode: 1, durationSeconds: 0)
        }

        let escaped = scriptFile.path.replacingOccurrences(of: "'", with: "'\\''")
        let cwd = workspaceRoot ?? tempDir
        let res = await runShellCommand("\(cmdPrefix) '\(escaped)'", in: cwd, timeoutSeconds: 18)
        return CodeRunResult(language: language, output: res.output, exitCode: res.exitCode, durationSeconds: res.duration)
    }

    // MARK: - In-App 1-Click Ollama Installer for Friends

    static func installOllamaLocally(onStatus: @MainActor (String) -> Void) async -> Result<Void, Error> {
        // Already installed? Just launch it!
        if OllamaClient.detectOllamaInstallation() != nil {
            await onStatus("Starting Ollama…")
            _ = OllamaClient.launchLocalOllama()
            return .success(())
        }

        let fm = FileManager.default
        let userApps = fm.homeDirectoryForCurrentUser.appending(path: "Applications")
        try? fm.createDirectory(at: userApps, withIntermediateDirectories: true)

        let tmpDir = fm.temporaryDirectory.appending(path: "LambDa-ollama-\(UUID().uuidString)")
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let zipPath = tmpDir.appending(path: "Ollama-darwin.zip")
        await onStatus("Downloading Ollama for macOS…")

        let dl = await runShellCommand(
            "curl -fsSL --connect-timeout 15 --max-time 240 'https://ollama.com/download/Ollama-darwin.zip' -o '\(zipPath.path)'",
            in: tmpDir,
            timeoutSeconds: 250
        )
        guard dl.exitCode == 0, fm.fileExists(atPath: zipPath.path) else {
            return .failure(ChatIssue.message("Could not download Ollama automatically. Please install from https://ollama.com/download."))
        }

        await onStatus("Unpacking Ollama.app into ~/Applications…")
        let unpack = await runShellCommand(
            "ditto -xk '\(zipPath.path)' '\(tmpDir.path)' && rm -rf '\(userApps.path)/Ollama.app' && mv '\(tmpDir.path)/Ollama.app' '\(userApps.path)/Ollama.app'",
            in: tmpDir,
            timeoutSeconds: 45
        )
        guard unpack.exitCode == 0, fm.fileExists(atPath: userApps.appending(path: "Ollama.app").path) else {
            return .failure(ChatIssue.message("Failed to unpack Ollama.app. Please install manually from https://ollama.com/download."))
        }

        await onStatus("Launching Ollama…")
        _ = OllamaClient.launchLocalOllama()
        return .success(())
    }
}
