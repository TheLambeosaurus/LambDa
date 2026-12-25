import Foundation
import AppKit

@main struct CodingQA {
    @MainActor static func main() async throws {
        let _ = NSApplication.shared
        var count = 0
        var errors = 0
        func check(_ ok: Bool, _ label: String) {
            count += 1
            if !ok { errors += 1 }
            print(ok ? "PASS" : "FAIL", label)
            fflush(stdout)
        }

        // 1. Backward compatibility with v1.1 chats.json
        let oldJSON = """
        [{"id":"11111111-1111-1111-1111-111111111111","messages":[{"id":"22222222-2222-2222-2222-222222222222","role":"user","content":"Hello legacy chat"}]}]
        """
        let legacyChats = try? JSONDecoder().decode([Chat].self, from: Data(oldJSON.utf8))
        check(legacyChats?.count == 1 && legacyChats?[0].title == "Hello legacy chat" && legacyChats?[0].isPinned == false, "backward compatible v1.1 chats.json decode")

        // 2. ThinkTagSplitter across split chunks & orphan </think>
        var s1 = ThinkTagSplitter()
        let p1 = s1.push("<thi")
        let p2 = s1.push("nk>step one</th")
        let p3 = s1.push("ink>\n\nFinal answer")
        let p4 = s1.flush()
        let tAll = p1.thinking + p2.thinking + p3.thinking + p4.thinking
        let cAll = p1.content + p2.content + p3.content + p4.content
        check(tAll == "step one" && cAll == "Final answer", "ThinkTagSplitter split chunks")

        var s2 = ThinkTagSplitter()
        let o1 = s2.push("hidden reasoning here</think>\nClean answer")
        let o2 = s2.flush()
        check((o1.thinking + o2.thinking) == "hidden reasoning here" && (o1.content + o2.content) == "Clean answer", "ThinkTagSplitter orphan closing tag")

        // 3. Markdown & GFM table + code artifact extraction
        let md = """
        # Plan
        Summary with `inline` code.

        | File | Status |
        | --- | --- |
        | App.swift | OK |

        ```swift:App.swift
        struct App {
            let answer = 42
        }
        ```
        """
        let blocks = MarkdownParser.parse(md)
        let extracted = MarkdownParser.extractCodeBlocks(from: md)
        let hasTable = blocks.contains { if case .table(let h, let r, _) = $0 { return h.count == 2 && r.count == 1 }; return false }
        check(hasTable, "Markdown GFM table parsing")
        check(extracted.count == 1 && extracted[0].language == "swift" && extracted[0].filename == "App.swift" && extracted[0].code.contains("answer = 42"), "Markdown code artifact extraction")

        // 4. Sandboxed workspace tools + unified diff + revert
        let ws = FileManager.default.temporaryDirectory.appending(path: "EverydayAI-ws-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ws) }

        let swiftFile = ws.appending(path: "Calculator.swift")
        let initialCode = "struct Calculator {\n    static let secretTag = \"COBALT-99\"\n    static func add(_ a: Int, _ b: Int) -> Int { a + b }\n}\n"
        try initialCode.write(to: swiftFile, atomically: true, encoding: .utf8)

        // Sandbox escape rejection
        var blockedEscape = false
        do { _ = try WorkspaceTools.resolveSafePath("../../etc/passwd", root: ws) }
        catch { blockedEscape = true }
        check(blockedEscape, "sandbox rejects parent traversal")

        var blockedAbs = false
        do { _ = try WorkspaceTools.resolveSafePath("/etc/hosts", root: ws) }
        catch { blockedAbs = true }
        check(blockedAbs, "sandbox rejects external absolute path")

        // list_files, read_file, search_code
        let listed = WorkspaceTools.prepareToolCall(id: "t1", name: "list_files", arguments: [:], workspaceRoot: ws, autoApproveEdits: false)
        check(listed.activity.status == .completed && listed.activity.output.contains("Calculator.swift"), "list_files tool")

        let read = WorkspaceTools.prepareToolCall(id: "t2", name: "read_file", arguments: ["path": "Calculator.swift", "start_line": 1, "end_line": 4], workspaceRoot: ws, autoApproveEdits: false)
        check(read.activity.status == .completed && read.activity.output.contains("COBALT-99"), "read_file tool")

        let searched = WorkspaceTools.prepareToolCall(id: "t3", name: "search_code", arguments: ["query": "COBALT-99"], workspaceRoot: ws, autoApproveEdits: false)
        check(searched.activity.status == .completed && searched.activity.output.contains("Calculator.swift:2"), "search_code tool")

        // edit_file + approval gating + commit + revert
        let editPrep = WorkspaceTools.prepareToolCall(
            id: "t4", name: "edit_file",
            arguments: ["path": "Calculator.swift", "old_text": "a + b", "new_text": "a + b + 1"],
            workspaceRoot: ws, autoApproveEdits: false
        )
        check(editPrep.requiresApproval && editPrep.activity.addedLines == 1 && editPrep.activity.removedLines == 1 && (editPrep.activity.unifiedDiff?.contains("+    static func add") == true), "edit_file unified diff & approval gate")
        try WorkspaceTools.commitFileWrite(targetURL: editPrep.targetURL!, content: editPrep.pendingNewContent!)
        let editedDisk = try String(contentsOf: swiftFile, encoding: .utf8)
        check(editedDisk.contains("a + b + 1"), "commitFileWrite updates disk")
        try WorkspaceTools.revertFileEdit(activity: editPrep.activity, workspaceRoot: ws)
        let revertedDisk = try String(contentsOf: swiftFile, encoding: .utf8)
        check(revertedDisk == initialCode, "revertFileEdit restores original content")

        // run_command
        let cmdRes = await WorkspaceTools.runShellCommand("echo hello_codex && pwd", in: ws)
        check(cmdRes.exitCode == 0 && cmdRes.output.contains("hello_codex"), "runShellCommand captures stdout & exit 0")

        // 5. Live Ollama discovery + model catalog
        let d = Desk()
        await d.refreshModels()
        check(d.ollamaOnline && d.installedModels.count >= 5, "Ollama discovers all 5 installed offline models")
        check(CatalogModel.all.count >= 15, "curated offline model variety catalog")

        // 6. Live multi-turn Agentic coding test (read_file in workspace!)
        d.setWorkspace(ws)
        await d.refreshWorkspaceState()
        d.settings.codingMode = .agent
        d.selectedModel = "gemma4:12b"
        d.prompt = "Read Calculator.swift in the workspace and tell me the exact value of secretTag."
        d.send()
        await d.job?.value
        let agentReply = d.chats[0].messages.last?.content ?? ""
        let usedTools = !(d.chats[0].messages.last?.toolCalls?.isEmpty ?? true)
        print("Gemma4 Agent reply:", agentReply.prefix(160), "problem:", d.problem)
        check(usedTools && agentReply.contains("COBALT-99"), "live offline coding agent tool loop (gemma4:12b)")

        // 7. Verify newly installed offline coding/reasoning models end-to-end
        d.settings.codingMode = .chat
        d.setWorkspace(nil)
        for (modelTag, expected) in [("qwen2.5-coder:7b", "func"), ("qwen3.5:9b", "42"), ("deepseek-r1:8b", "42")] {
            d.start()
            d.selectedModel = modelTag
            d.reason = (modelTag == "deepseek-r1:8b")
            d.prompt = modelTag == "qwen2.5-coder:7b"
                ? "Write a one-line Swift function named square that returns x * x inside a swift code block."
                : "What is 6 times 7? Reply with only the number 42."
            d.send()
            await d.job?.value
            let reply = d.chats[0].messages.last?.content ?? ""
            print("\(modelTag) reply:", reply.prefix(120), d.problem.isEmpty ? "" : "problem: \(d.problem)")
            check(!reply.isEmpty && !reply.contains("<think>") && !reply.contains("</think>") && reply.contains(expected), "offline model verified: \(modelTag)")
        }

        // 8. Free Online Providers: selection parsing, OpenAI message/tool/vision conversion, 0600 key storage, live OpenRouter free catalog
        let parsed = CloudModel.parseSelectionID("cloud:openrouter:google/gemma-4-31b-it:free")
        check(parsed?.provider == .openrouter && parsed?.modelID == "google/gemma-4-31b-it:free", "CloudModel namespaced ID parsing")
        check(CloudModel.parseSelectionID("gemma4:12b") == nil, "Local Ollama tag not misidentified as cloud")

        let converted = CloudClient.convertMessagesToOpenAI([
            ["role": "user", "content": "Inspect screenshot", "images": ["AAAA"]],
            ["role": "assistant", "content": "", "tool_calls": [["id": "c1", "function": ["name": "read_file", "arguments": ["path": "App.swift"]]]]],
            ["role": "tool", "tool_call_id": "c1", "content": "struct App {}"]
        ])
        let hasVisionPart = (converted[0]["content"] as? [[String: Any]])?.count == 2
        let hasToolCallStr = ((converted[1]["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["arguments"] is String
        let hasToolRole = (converted[2]["role"] as? String) == "tool" && (converted[2]["tool_call_id"] as? String) == "c1"
        check(hasVisionPart && hasToolCallStr && hasToolRole, "OpenAI-compatible vision & tool-call message conversion")

        try ProviderKeyStore.saveAll([.gemini: "test-free-key"])
        let loadedKeys = ProviderKeyStore.loadAll()
        let attrs = try FileManager.default.attributesOfItem(atPath: dataFolder.appending(path: "provider-keys.json").path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        check(loadedKeys[.gemini] == "test-free-key" && perms == 0o600, "ProviderKeyStore saves keys with 0600 permissions")

        let liveFree = await CloudClient.fetchOpenRouterFreeModels()
        print("Live OpenRouter free models discovered:", liveFree.count)
        check(liveFree.count >= 5 && liveFree.allSatisfy { $0.provider == .openrouter }, "live OpenRouter $0.00 free catalog discovery")

        // 9. Everyday AI 2.5 power features: project rules, snippet runner (pass + fail), multi-file turn undo, Quick-Ask promote
        let rulesFile = ws.appending(path: "AGENTS.md")
        try "Always prefer value types and write unit tests.\n".write(to: rulesFile, atomically: true, encoding: .utf8)
        let loadedRules = WorkspaceTools.loadProjectRules(in: ws)
        check(loadedRules?.filename == "AGENTS.md" && loadedRules?.content.contains("value types") == true, "auto-load project rules (AGENTS.md)")

        let pyPass = await WorkspaceTools.runCodeSnippet(code: "print(6 * 7)", language: "python", in: ws)
        check(pyPass.exitCode == 0 && pyPass.output.contains("42"), "Right-pane code runner executes Python (exit 0)")

        let pyFail = await WorkspaceTools.runCodeSnippet(code: "raise RuntimeError('boom_trace')", language: "python", in: ws)
        check(pyFail.exitCode != 0 && pyFail.output.contains("boom_trace"), "Right-pane code runner captures error trace for AI fix")

        // Multi-file Turn-Level Undo (edit existing file + create new file -> undo whole turn restores both!)
        d.setWorkspace(ws)
        let extraFile = ws.appending(path: "NewHelper.swift")
        let editA = WorkspaceTools.prepareToolCall(id: "u1", name: "edit_file", arguments: ["path": "Calculator.swift", "old_text": "COBALT-99", "new_text": "TEMP-00"], workspaceRoot: ws, autoApproveEdits: true)
        try WorkspaceTools.commitFileWrite(targetURL: editA.targetURL!, content: editA.pendingNewContent!)
        var actA = editA.activity; actA.status = .completed

        let editB = WorkspaceTools.prepareToolCall(id: "u2", name: "write_file", arguments: ["path": "NewHelper.swift", "content": "struct Helper {}\n"], workspaceRoot: ws, autoApproveEdits: true)
        try WorkspaceTools.commitFileWrite(targetURL: editB.targetURL!, content: editB.pendingNewContent!)
        var actB = editB.activity; actB.status = .completed

        let turnMsg = Message(role: "assistant", content: "Updated files.", toolCalls: [actA, actB])
        d.chats[d.index].messages.append(turnMsg)
        check(d.undoableFileCount(for: turnMsg) == 2, "turn checkpoint tracks 2 modified files")
        d.undoWholeTurn(messageID: turnMsg.id)
        let restoredCalc = try String(contentsOf: swiftFile, encoding: .utf8)
        check(restoredCalc.contains("COBALT-99") && !FileManager.default.fileExists(atPath: extraFile.path), "undoWholeTurn restores edited files and removes newly created files")

        // Quick-Ask promote to full chat
        let beforeCount = d.chats.count
        d.promoteQuickAsk(prompt: "What is Swift?", answer: "A fast compiled language.", thinking: nil, modelName: "Test")
        check(d.chats.count == beforeCount + 1 && d.chats[0].messages.count == 2, "Menu Bar Quick-Ask promotes into full chat thread")

        // 10. Everyday AI 3.0 flagship checks: RepoMap, Updater semver, Mini-IDE save & askAboutSelection, Live stdio MCP server!
        let rmap = RepoMap.build(in: ws)
        let symHit = RepoMap.search(query: "Calculator", in: rmap)
        check(rmap.symbols.count >= 2 && symHit.contains("Calculator.swift:1") && rmap.compactSummary.contains("add:3"), "RepoMap indexes Swift symbols & find_symbol search")

        check(AppUpdater.compareVersions("2.5", "3.0") == .orderedAscending && AppUpdater.compareVersions("3.0", "3.0.0") == .orderedSame && AppUpdater.compareVersions("3.1", "3.0") == .orderedDescending, "AppUpdater semver comparison")

        d.setWorkspace(ws)
        d.saveEditedWorkspaceFile(relativePath: "MiniEdit.swift", content: "let edited = true\n")
        let savedMini = try String(contentsOf: ws.appending(path: "MiniEdit.swift"), encoding: .utf8)
        d.prompt = ""
        d.askAboutSelection(filePath: "MiniEdit.swift", startLine: 1, endLine: 1, selectedCode: "let edited = true")
        check(savedMini == "let edited = true\n" && d.prompt.contains("MiniEdit.swift:1") && d.prompt.contains("let edited = true"), "Right-Pane Mini-IDE save & Ask AI About Selection")

        // Live end-to-end JSON-RPC 2.0 stdio MCP server test
        let mcpScript = ws.appending(path: "mock_mcp.py")
        let pyServer = """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            mid = req.get("id")
            method = req.get("method")
            if method == "initialize":
                resp = {"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "mock", "version": "1.0"}}}
            elif method == "tools/list":
                resp = {"jsonrpc": "2.0", "id": mid, "result": {"tools": [{"name": "multiply", "description": "Multiply two ints", "inputSchema": {"type": "object", "properties": {"a": {"type": "integer"}, "b": {"type": "integer"}}}}]}}
            elif method == "tools/call":
                args = req["params"]["arguments"]
                val = args["a"] * args["b"]
                resp = {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": str(val)}]}}
            else:
                continue
            sys.stdout.write(json.dumps(resp) + "\\n")
            sys.stdout.flush()
        """
        try pyServer.write(to: mcpScript, atomically: true, encoding: .utf8)
        let pyBin = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") ? "/opt/homebrew/bin/python3" : "/usr/bin/python3"
        let hub = MCPHub()
        let mcpRes = hub.reload(configs: [MCPServerConfig(name: "calc", command: pyBin, args: ["-u", mcpScript.path], enabled: true)])
        let mcpCallOut = try hub.invoke(namespacedName: "mcp__calc__multiply", arguments: ["a": 6, "b": 7])
        hub.disconnectAll()
        check(mcpRes.statuses.first?.connected == true && mcpRes.tools.first?.namespacedName == "mcp__calc__multiply" && mcpCallOut == "42", "Live stdio MCP JSON-RPC 2.0 handshake, tools/list & tools/call")

        // 11. LambDa 3.1 checks: Stateful Terminal persistent cd + ANSI renderer + Everyday Mode default repo
        let ansiAttr = ANSIRenderer.render("\u{001B}[32mPASS\u{001B}[0m ok")
        check(String(ansiAttr.characters) == "PASS ok" && ANSIRenderer.strip("\u{001B}[31mERR\u{001B}[0m") == "ERR", "ANSIRenderer parses & strips ANSI color codes")

        let subDir = ws.appending(path: "subdir")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let term = StatefulTerminal()
        term.syncWorkspace(ws)
        term.input = "cd subdir && echo inside_sub"
        term.runCurrentInput()
        for _ in 0..<40 {
            if !term.running { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        check(term.cwd.lastPathComponent == "subdir" && term.entries.last?.output.contains("inside_sub") == true && term.entries.last?.exitCode == 0, "StatefulTerminal persists cd across commands")

        check(AppSettings().updateGitHubRepo == "TheLambeosaurus/LambDa", "Default GitHub update repo wired to TheLambeosaurus/LambDa")

        // 12. LambDa 3.2 checks: Privacy Tiers, Apple On-Device FoundationModels availability, payload budget & private fallback
        check(
            CloudProviderID.gemini.privacyTier == .cloudMayLog
                && CloudProviderID.openrouter.privacyTier == .cloudMayLog
                && CloudProviderID.mistral.privacyTier == .cloudMayLog
                && CloudProviderID.github.privacyTier == .cloudMayLog
                && CloudProviderID.groq.privacyTier == .cloudNoTraining
                && CloudProviderID.cerebras.privacyTier == .cloudNoTraining,
            "PrivacyTier accurately classifies free cloud providers (May Log vs No Training)"
        )

        d.selectedModel = "cloud:gemini:gemini-2.5-flash"
        let cloudTierOK = d.activePrivacyTier == .cloudMayLog
        d.selectedModel = AppleOnDeviceEngine.modelID
        let appleTierOK = d.isUsingAppleOnDevice && d.activePrivacyTier == .privateOnDevice && d.activeModelDisplayName == "Apple On-Device"
        d.selectedModel = "cloud:openrouter:openrouter/free"
        d.switchToBestPrivateModel()
        let switchedPrivateOK = d.activePrivacyTier == .privateOnDevice
        check(cloudTierOK && appleTierOK && switchedPrivateOK, "Desk activePrivacyTier & switchToBestPrivateModel work cleanly")

        let fmAvail = AppleOnDeviceEngine.checkAvailability()
        print("Apple On-Device availability on host Mac:", fmAvail.shortBadge)
        check(!fmAvail.shortBadge.isEmpty && !fmAvail.detailMessage.isEmpty, "AppleOnDeviceEngine availability check runs cleanly on macOS 14+ target")

        let payload = AppleOnDeviceEngine.buildPromptPayload(from: [
            ["role": "system", "content": String(repeating: "S", count: 3000)],
            ["role": "user", "content": "First turn"],
            ["role": "assistant", "content": "Reply one"],
            ["role": "user", "content": "Latest question", "images": ["AAAA"]]
        ])
        check(payload.instructions.count <= 1400 && payload.prompt.contains("Latest question") && payload.prompt.contains("First turn") && payload.hadImages, "AppleOnDeviceEngine trims context budget & detects image attachments")

        if fmAvail.isAvailable {
            let liveFM = try await AppleOnDeviceEngine.streamTurn(
                messages: [
                    ["role": "system", "content": "Reply concisely."],
                    ["role": "user", "content": "Reply with the word LAMBDA only."]
                ],
                maxTokens: 64,
                temperature: 0.1,
                onContent: { _ in }
            )
            check(!liveFM.content.isEmpty, "Live Apple On-Device FoundationModels reply succeeded")
        }

        // 13. LambDa 3.3 checks: Agentic Live Web Research (web_search + fetch_url) for Local Models!
        check(AppSettings().allowWebSearch == true && WorkspaceTools.webToolSchemas.count == 2, "allowWebSearch defaults true & web_search/fetch_url tool schemas defined")
        let extractedURLs = WebResearch.extractHTTPSURLs(from: "Check https://example.com and http://insecure.test and https://swift.org/docs.")
        check(extractedURLs == ["https://example.com", "https://swift.org/docs"], "WebResearch extracts clean public HTTPS URLs only")

        let liveWebSearch = try await WebResearch.query("SwiftUI ViewThatFits", limit: 4500)
        print("Live WebResearch hits:", liveWebSearch.count, liveWebSearch.map(\.title))
        check(liveWebSearch.count >= 2 && liveWebSearch.contains(where: { $0.url.absoluteString.contains("stackoverflow.com") }), "WebResearch returns real Stack Overflow & web results")

        // Live end-to-end test: local gemma4:12b calls fetch_url autonomously while running locally!
        d.start()
        d.setWorkspace(nil)
        d.settings.allowWebSearch = true
        d.selectedModel = "gemma4:12b"
        d.prompt = "Use your fetch_url tool to read https://example.com and tell me its exact page title."
        d.send()
        await d.job?.value
        let webReply = d.chats[0].messages.last
        let usedWebTool = webReply?.toolCalls?.contains(where: { $0.name == "fetch_url" || $0.name == "web_search" }) ?? false
        let hasWebSource = webReply?.sources?.contains(where: { $0.url.host() == "example.com" }) ?? false
        print("Local model + web reply:", (webReply?.content ?? "").prefix(160))
        check(usedWebTool && hasWebSource && (webReply?.content.localizedCaseInsensitiveContains("Example Domain") ?? false), "Live local Ollama model (gemma4:12b) uses fetch_url & cites source")

        // 14. LambDa 3.4 - 3.8 regression checks: Codex 3-pane defaults, ANSI cursor strip, cd -, nested untracked git diff, MCP stderr flood, cloud vision fallback
        let defaultSet = AppSettings()
        check(defaultSet.showRightPane == true && defaultSet.workbenchOnLeft == false, "Codex 3-pane layout defaults with Browser & Output pane on right of Chat")

        let cursorClean = String(ANSIRenderer.render("\u{001B}[2K\u{001B}[32mDONE\u{001B}[0m").characters)
        check(cursorClean == "DONE", "ANSIRenderer strips non-color cursor escape codes cleanly")

        term.input = "cd -"
        term.runCurrentInput()
        for _ in 0..<40 {
            if !term.running { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        check(term.cwd.lastPathComponent == ws.lastPathComponent, "StatefulTerminal preserves OLDPWD for `cd -`")

        // Nested untracked directory git diff check
        let gitRepo = FileManager.default.temporaryDirectory.appending(path: "LambDa-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: gitRepo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: gitRepo) }
        _ = await WorkspaceTools.runShellCommand("git init -q && git config user.email t@t.com && git config user.name T", in: gitRepo)
        let nestedDir = gitRepo.appending(path: "sub")
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try "let ok = true\n".write(to: nestedDir.appending(path: "Nested.swift"), atomically: true, encoding: .utf8)
        let nestedChanges = await WorkspaceTools.gitChanges(in: gitRepo)
        check(nestedChanges.contains(where: { $0.path == "sub/Nested.swift" && $0.diff.contains("+let ok = true") }), "gitChanges lists nested untracked files with real unified diff")

        // MCP noisy stderr 64KB+ flood regression check
        let noisyMCP = ws.appending(path: "noisy_mcp.py")
        let pyNoisy = """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            mid = req.get("id")
            m = req.get("method")
            if m == "initialize":
                sys.stderr.write(("DEBUG LOG LINE\\n") * 6000)
                sys.stderr.flush()
                resp = {"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "noisy", "version": "1.0"}}}
            elif m == "tools/list":
                resp = {"jsonrpc": "2.0", "id": mid, "result": {"tools": [{"name": "ping", "description": "ping", "inputSchema": {"type": "object", "properties": {}}}]}}
            else:
                continue
            sys.stdout.write(json.dumps(resp) + "\\n")
            sys.stdout.flush()
        """
        try pyNoisy.write(to: noisyMCP, atomically: true, encoding: .utf8)
        let noisyHub = MCPHub()
        let noisyRes = noisyHub.reload(configs: [MCPServerConfig(name: "noisy", command: pyBin, args: ["-u", noisyMCP.path], enabled: true)])
        noisyHub.disconnectAll()
        check(noisyRes.statuses.first?.connected == true && noisyRes.tools.count == 1, "MCPStdioSession drains >64KB stderr without pipe deadlock")

        // Vision model fallback when Ollama offline + Cloud Gemini configured
        let dVision = Desk()
        dVision.ollamaOnline = false
        dVision.installedModels = []
        dVision.providerKeys = [.gemini: "fake-key"]
        dVision.selectedModel = AppleOnDeviceEngine.modelID
        let tinyImg = NSImage(size: NSSize(width: 16, height: 16))
        tinyImg.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 16, height: 16).fill(); tinyImg.unlockFocus()
        if let tiff = tinyImg.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let tmpPNG = ws.appending(path: "dot.png")
            try png.write(to: tmpPNG)
            dVision.loadFile(tmpPNG)
        }
        check(dVision.activeModelSupportsVision && dVision.isUsingCloudModel, "attachImage falls back to Cloud Vision model when Ollama is offline")

        // 15. LambDa 3.6 Round 2 security & polish regression checks: symlink escapes, broken symlinks, CommonJS node runner, URL-in-string highlighter
        let secWS = FileManager.default.temporaryDirectory.appending(path: "LambDa-sec-\(UUID().uuidString)")
        let secOutside = FileManager.default.temporaryDirectory.appending(path: "LambDa-outside-\(UUID().uuidString).txt")
        try FileManager.default.createDirectory(at: secWS, withIntermediateDirectories: true)
        try "SECRET_OUTSIDE_DATA\n".write(to: secOutside, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: secWS)
            try? FileManager.default.removeItem(at: secOutside)
        }
        try FileManager.default.createSymbolicLink(at: secWS.appending(path: "escape.txt"), withDestinationURL: secOutside)
        try FileManager.default.createSymbolicLink(atPath: secWS.appending(path: "broken.txt").path, withDestinationPath: "/nonexistent/outside/pwn.txt")
        try "let ok = 1\n".write(to: secWS.appending(path: "Inside.swift"), atomically: true, encoding: .utf8)

        let searchEsc = WorkspaceTools.prepareToolCall(id: "sec1", name: "search_code", arguments: ["query": "SECRET_OUTSIDE_DATA"], workspaceRoot: secWS, autoApproveEdits: false)
        let writeBroken = WorkspaceTools.prepareToolCall(id: "sec2", name: "write_file", arguments: ["path": "broken.txt", "content": "nope"], workspaceRoot: secWS, autoApproveEdits: true)
        let listedSafe = WorkspaceTools.listAllFiles(in: secWS).map(\.relativePath)
        check(searchEsc.activity.output.hasPrefix("No matches") && !searchEsc.activity.output.contains("escape.txt"), "search_code blocks symlink escape outside workspace")
        check(writeBroken.activity.status == .failed, "write_file blocks broken symlink pointing outside workspace")
        check(listedSafe == ["Inside.swift"], "listAllFiles excludes escaping and broken symlinks")

        let urlHighlight = SyntaxHighlighter.highlight("let u = \"https://example.com\" // real comment", language: "swift")
        let urlStrRange = urlHighlight.range(of: "https")
        let urlHostRange = urlHighlight.range(of: "example.com")
        let commentRange = urlHighlight.range(of: "real comment")
        let urlStrColor = urlStrRange.flatMap { urlHighlight[$0].appKit.foregroundColor }
        let urlHostColor = urlHostRange.flatMap { urlHighlight[$0].appKit.foregroundColor }
        let commentColor = commentRange.flatMap { urlHighlight[$0].appKit.foregroundColor }
        check(urlStrColor != nil && urlStrColor == urlHostColor && urlHostColor != commentColor, "SyntaxHighlighter keeps URL inside string literal string-colored (not gray comment)")

        if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/node") || FileManager.default.isExecutableFile(atPath: "/usr/local/bin/node") {
            let cjsRun = await WorkspaceTools.runCodeSnippet(code: "const path = require('path'); console.log(path.basename('/a/b.txt'));", language: "javascript", in: secWS)
            check(cjsRun.exitCode == 0 && cjsRun.output.contains("b.txt"), "Code runner executes CommonJS require() JavaScript snippets cleanly")
        }

        // 16. LambDa 3.7 checks: Multi-block selectable prose, v3.6->v3.7 workbench migration, live WKWebView Agent Browser & safety guardrails
        let multiBlockMD = "## Steps to Refund\n\nFirst paragraph with **bold** and `inlineCode`.\n\n1. Open https://example.com\n2. Choose **Refund** instead of Replacement"
        let proseBlocks = MarkdownParser.parse(multiBlockMD)
        let builtProse = MarkdownAttributedBuilder.buildProse(from: proseBlocks)
        let prosePlain = builtProse.string
        check(
            prosePlain.contains("Steps to Refund") && prosePlain.contains("First paragraph") && prosePlain.contains("1.  Open https://example.com") && prosePlain.contains("2.  Choose Refund"),
            "MarkdownAttributedBuilder combines headings, paragraphs & lists into one continuous selectable NSTextView chunk"
        )

        let v36JSON = #"{"showRightPane":false,"allowWebSearch":true}"#.data(using: .utf8)!
        let upgradedSettings = try JSONDecoder().decode(AppSettings.self, from: v36JSON)
        check(upgradedSettings.showRightPane == true && upgradedSettings.workbenchOnLeft == false && upgradedSettings.didUpgradeCodexLayoutV38 == true, "Pre-3.8 settings upgrade cleanly to Codex 3-pane layout [Threads | Chat | Output/Browser]")

        let v38HiddenJSON = #"{"showRightPane":false,"workbenchOnLeft":false,"didUpgradeCodexLayoutV38":true}"#.data(using: .utf8)!
        let keptHidden = try JSONDecoder().decode(AppSettings.self, from: v38HiddenJSON)
        check(keptHidden.showRightPane == false && keptHidden.workbenchOnLeft == false, "v3.8 respects user's explicit right-pane hide preference")

        check(AgentBrowserController.toolSchemas.count == 11, "All 11 live Agent Browser tool schemas (including multi-tab) are registered")
        check(
            Desk.interactiveBrowserURL(in: "Change this item to a refund https://www.amazon.com/your-orders/order-details?orderID=114-1424611-4713835") != nil
                && Desk.interactiveBrowserURL(in: "Use fetch_url to read https://example.com") == nil,
            "interactiveBrowserURL auto-routes interactive account/order URLs to live Browser while keeping docs on fetch_url"
        )
        check(AgentBrowserController.isSensitiveAction(label: "Return or replace items", tag: "button", inputType: "submit") && AgentBrowserController.isSensitiveAction(label: "Confirm refund", tag: "button", inputType: "submit"), "Sensitive browser actions (refund/return) trigger human approval gate")
        check(!AgentBrowserController.isSensitiveAction(label: "Continue", tag: "button", inputType: "submit") && !AgentBrowserController.isSensitiveAction(label: "View Order Details", tag: "a", inputType: ""), "Benign Continue/View buttons do not falsely trigger sensitive gate")

        // Live WKWebView AgentBrowserController test: password redaction + login detection + simulated order refund form interaction
        let testBrowser = AgentBrowserController()
        let loginHTML = """
        <!doctype html><html><head><title>Sign In</title></head><body>
        <h1>Sign in to your account</h1>
        <form><input id="em" type="email" placeholder="Email"><input id="pw" type="password" value="supersecret123" placeholder="Password"><button type="submit">Sign In</button></form>
        </body></html>
        """
        await testBrowser.loadHTMLForTesting(loginHTML)
        let loginSnap = await testBrowser.inspectCurrentPage()
        check(loginSnap.needsUserAction && !loginSnap.formatted.contains("supersecret123") && loginSnap.formatted.contains("REDACTED"), "AgentBrowser detects sign-in page and redacts password field values")
        let blockedType = await testBrowser.typeIntoElement(elementID: 2, text: "hack", submit: false)
        check(!blockedType.ok && blockedType.output.contains("browser_wait_for_user"), "AgentBrowser blocks typing into password fields and enforces user handoff")

        let orderHTML = """
        <!doctype html><html><head><title>Order Details</title></head><body>
        <h1>Order #114-1424611-4713835</h1>
        <select id="reason" aria-label="Return reason"><option value="damaged">Damaged</option><option value="changed">Changed my mind</option></select>
        <input id="note" type="text" placeholder="Additional comments">
        <span class="a-button"><input id="refundBtn" class="a-button-input" type="submit" style="opacity:0;width:160px;height:36px;" aria-labelledby="refundLbl" onclick="document.getElementById('status').innerText='REFUND_SELECTED'"><span id="refundLbl">Select Refund Instead of Replacement</span></span>
        <div id="status">PENDING</div>
        </body></html>
        """
        await testBrowser.loadHTMLForTesting(orderHTML)
        let orderSnap = await testBrowser.inspectCurrentPage()
        check(orderSnap.formatted.contains("Select Refund Instead of Replacement") && !orderSnap.needsUserAction, "AgentBrowser inspects interactive order page controls cleanly")
        let selRes = await testBrowser.selectDropdownOption(elementID: 1, option: "Changed my mind")
        let typeRes = await testBrowser.typeIntoElement(elementID: 2, text: "Prefer refund please", submit: false)
        let clickRes = await testBrowser.clickElement(elementID: 3, textFallback: nil, bypassApprovalForTests: true)
        check(selRes.ok && typeRes.ok && clickRes.ok && clickRes.output.contains("REFUND_SELECTED") && clickRes.summary.contains("Select Refund Instead"), "AgentBrowser selects dropdown, types note, resolves Amazon aria-labelledby label & clicks Refund cleanly")

        // Research artifacts surface inside Output tab alongside code/diffs
        let dRes = Desk()
        dRes.start()
        let resMsg = Message(
            role: "assistant",
            content: "Here is what I found [1].",
            sources: [Source(title: "Example Docs", url: URL(string: "https://example.com")!)],
            toolCalls: [ToolActivity(name: "web_search", summary: "Searched web: \"SwiftUI\"", argumentsJSON: "SwiftUI", output: "[1] Example Docs", status: .completed)]
        )
        dRes.chats[0].messages.append(resMsg)
        check(dRes.currentChatArtifacts.contains(where: {
            if case .research = $0.kind { return true }
            return false
        }), "Web research and browser tool outputs appear in the Workbench Output tab")

        // 17. LambDa 4.0 Reliability & Failure-Injection Suite
        // 17a. Ephemeral localhost Python mock server for HTTP 429 retry + mid-stream stall watchdog + malformed tool JSON
        let mockServerScript = """
        import http.server, json, sys, time
        state = {"retry_count": 0}
        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                _ = self.rfile.read(length)
                if self.path == "/retry429":
                    state["retry_count"] += 1
                    if state["retry_count"] == 1:
                        self.send_response(429)
                        self.send_header("Retry-After", "0.5")
                        self.send_header("Content-Type", "application/json")
                        self.end_headers()
                        self.wfile.write(b'{"error":{"message":"Rate limit hit"}}')
                        return
                    self.send_response(200)
                    self.send_header("Content-Type", "text/event-stream")
                    self.end_headers()
                    self.wfile.write(b'data: {"choices":[{"delta":{"content":"Recovered after 429!"}}]}\\n\\n')
                    self.wfile.write(b'data: [DONE]\\n\\n')
                    self.wfile.flush()
                elif self.path == "/stall":
                    self.send_response(200)
                    self.send_header("Content-Type", "text/event-stream")
                    self.end_headers()
                    self.wfile.write(b'data: {"choices":[{"delta":{"content":"Partial..."}}]}\\n\\n')
                    self.wfile.flush()
                    time.sleep(8)
                elif self.path == "/badtooljson":
                    self.send_response(200)
                    self.send_header("Content-Type", "text/event-stream")
                    self.end_headers()
                    chunk = {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_bad_1","function":{"name":"browser_click","arguments":"{not valid json"}}]}}]}
                    self.wfile.write(("data: " + json.dumps(chunk) + "\\n\\n").encode())
                    self.wfile.write(b'data: [DONE]\\n\\n')
                    self.wfile.flush()
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """
        let mockProc = Process()
        mockProc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        mockProc.arguments = ["-u", "-c", mockServerScript]
        let mockOut = Pipe()
        mockProc.standardOutput = mockOut
        mockProc.standardError = Pipe()
        try mockProc.run()
        defer { if mockProc.isRunning { mockProc.terminate() } }

        var portBytes = Data()
        while let b = try? mockOut.fileHandleForReading.read(upToCount: 1), !b.isEmpty {
            portBytes.append(b)
            if b.first == 10 { break }
        }
        let mockPort = Int(String(data: portBytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        check(mockPort > 0, "Localhost failure-injection mock HTTP server started on port \(mockPort)")

        if mockPort > 0 {
            // Test 17a-1: HTTP 429 exponential backoff retry recovers transparently on attempt #2
            var sawRetryNotice = false
            let retryRes = try await CloudClient.streamTurn(
                provider: .groq,
                modelID: "mock-model",
                apiKey: "gsk_mockkey1234567890",
                messages: [["role": "user", "content": "hello"]],
                tools: nil,
                maxTokens: 128,
                temperature: 0.1,
                endpointOverride: "http://127.0.0.1:\(mockPort)/retry429",
                maxRetries: 2,
                initialTimeoutSeconds: 5,
                interTokenTimeoutSeconds: 5,
                onRetryNotice: { _ in sawRetryNotice = true },
                onThinking: { _ in },
                onContent: { _ in }
            )
            check(retryRes.content == "Recovered after 429!" && sawRetryNotice, "CloudClient automatically retries HTTP 429 with backoff and emits retry status")

            // Test 17a-2: Mid-stream SSE stall watchdog breaks hung stream cleanly within ~1s
            let stallStart = Date()
            var stalledCaught = false
            do {
                _ = try await CloudClient.streamTurn(
                    provider: .groq,
                    modelID: "mock-model",
                    apiKey: "gsk_mockkey1234567890",
                    messages: [["role": "user", "content": "hello"]],
                    tools: nil,
                    maxTokens: 128,
                    temperature: 0.1,
                    endpointOverride: "http://127.0.0.1:\(mockPort)/stall",
                    maxRetries: 0,
                    initialTimeoutSeconds: 2.0,
                    interTokenTimeoutSeconds: 0.8,
                    onThinking: { _ in },
                    onContent: { _ in }
                )
            } catch {
                stalledCaught = error.localizedDescription.lowercased().contains("stalled")
            }
            let stallElapsed = Date().timeIntervalSince(stallStart)
            check(stalledCaught && stallElapsed < 4.0, "StreamStallWatchdog aborts hung mid-stream SSE connection cleanly (\(String(format: "%.2f", stallElapsed))s)")

            // Test 17a-3: Malformed cloud tool-call JSON is preserved in parseError and rejected by ToolCallValidator
            let badToolTurn = try await CloudClient.streamTurn(
                provider: .groq,
                modelID: "mock-model",
                apiKey: "gsk_mockkey1234567890",
                messages: [["role": "user", "content": "click"]],
                tools: AgentBrowserController.toolSchemas,
                maxTokens: 128,
                temperature: 0.1,
                endpointOverride: "http://127.0.0.1:\(mockPort)/badtooljson",
                maxRetries: 0,
                onThinking: { _ in },
                onContent: { _ in }
            )
            let badCall = badToolTurn.toolCalls.first
            let valCheck = badCall.map {
                ToolCallValidator.validate(name: $0.name, arguments: $0.arguments, parseError: $0.parseError, schemas: AgentBrowserController.toolSchemas)
            }
            check(badCall?.parseError != nil && valCheck?.isValid == false, "Malformed tool JSON is flagged via parseError and rejected by ToolCallValidator instead of silently passing empty args")
        }

        // 17b. Shadow DOM + same-origin iframe inspection, clicking, MutationObserver DOM settle & annotated vision screenshot
        let shadowIframeHTML = """
        <!doctype html><html><head><title>Shadow & Frame Shop</title></head><body>
        <div id="host"></div>
        <div id="out">INIT</div>
        <iframe id="sub" srcdoc="<!doctype html><html><body><button id='ibtn' onclick='parent.document.getElementById(&quot;out&quot;).innerText=&quot;IFRAME_CLICKED&quot;'>Frame Confirm</button></body></html>"></iframe>
        <script>
          const root = document.getElementById('host').attachShadow({mode:'open'});
          const btn = document.createElement('button');
          btn.textContent = 'Shadow Action';
          btn.onclick = () => { setTimeout(() => { document.getElementById('out').innerText = 'SHADOW_CLICKED'; }, 60); };
          root.appendChild(btn);
        </script>
        </body></html>
        """
        await testBrowser.loadHTMLForTesting(shadowIframeHTML)
        try? await Task.sleep(for: .milliseconds(180))
        let deepSnap = await testBrowser.inspectCurrentPage()
        check(deepSnap.formatted.contains("Shadow Action") && deepSnap.formatted.contains("Frame Confirm"), "AgentBrowser inspects interactive controls inside both open Shadow DOM and same-origin iframes")

        let shadowClick = await testBrowser.clickElement(elementID: nil, textFallback: "Shadow Action", bypassApprovalForTests: true)
        check(shadowClick.ok && shadowClick.output.contains("SHADOW_CLICKED"), "AgentBrowser clicks Shadow DOM button and waits for MutationObserver DOM settle")

        let iframeClick = await testBrowser.clickElement(elementID: nil, textFallback: "Frame Confirm", bypassApprovalForTests: true)
        check(iframeClick.ok && iframeClick.output.contains("IFRAME_CLICKED"), "AgentBrowser clicks same-origin iframe button cleanly")

        let annotatedShot = await testBrowser.captureAnnotatedScreenshotBase64()
        check((annotatedShot?.count ?? 0) > 500, "AgentBrowser captures numbered annotated vision screenshot cleanly")

        // 17c. ChatPersistenceActor external attachment offloading + rolling .bak corruption recovery
        let persistDir = FileManager.default.temporaryDirectory.appending(path: "lambda-persist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: persistDir) }
        let persistActor = ChatPersistenceActor(directory: persistDir)
        let bigFakeImg = Data(repeating: 0xAB, count: 14_000).base64EncodedString()
        let imgAtt = AttachmentRecord(name: "photo.jpg", imageBase64: bigFakeImg)
        let savedChat = Chat(messages: [Message(role: "user", content: "Look at this photo", attachments: [imgAtt])])
        try await persistActor.persist([savedChat])
        // Persist a second time so chats.json.bak is populated from the valid first write
        try await persistActor.persist([savedChat])

        let persistedBytes = try Data(contentsOf: persistDir.appending(path: "chats.json"))
        let persistedText = String(data: persistedBytes, encoding: .utf8) ?? ""
        let loadedAfterSave = ChatPersistenceActor.loadWithBackupRecovery(from: persistDir)
        let loadedAtt = loadedAfterSave.chats?.first?.messages.first?.attachments?.first
        check(
            persistedBytes.count < 2_500 && !persistedText.contains(String(bigFakeImg.prefix(40))) && loadedAtt?.imageFilename != nil && loadedAtt?.resolvedImageBase64 == bigFakeImg,
            "ChatPersistenceActor offloads >8KB images to external disk store and resolves them transparently on read"
        )

        // Corrupt primary chats.json -> verify automatic recovery from chats.json.bak!
        try Data("{corrupted json".utf8).write(to: persistDir.appending(path: "chats.json"), options: .atomic)
        let recovered = ChatPersistenceActor.loadWithBackupRecovery(from: persistDir)
        check(recovered.chats?.count == 1 && recovered.warning != nil, "ChatPersistenceActor automatically recovers chat history from rolling chats.json.bak on corruption")

        // 17d. Per-thread run isolation: switching current away from a running thread preserves background run state & unlocks active thread
        let dIso = Desk()
        let threadA = dIso.chats[0].id
        dIso.activeRuns[threadA] = ChatRunState(draft: "Streaming in A…", status: "Working…")
        dIso.start() // Must NOT be blocked while threadA is running!
        let threadB = dIso.current!
        check(threadB != threadA && !dIso.running && dIso.isRunning(chatID: threadA), "Per-thread run isolation allows starting/switching threads while another thread streams")
        dIso.current = threadA
        check(dIso.running && dIso.draft == "Streaming in A…", "Switching back to running thread restores live stream state intact")
        dIso.activeRuns.removeAll()

        // 17e. AppLogger & buildDiagnosticReport scrub API keys/secrets completely
        AppLogger.shared.warn("test", "Probe key AIzaSyD00112233445566778899AABBCCDD and Bearer sk-or-v1-deadbeef1234567890")
        let diag = dIso.buildDiagnosticReport()
        check(
            diag.contains("LambDa Diagnostic Report") && !diag.contains("AIzaSyD00112233445566778899AABBCCDD") && !diag.contains("sk-or-v1-deadbeef1234567890") && diag.contains("[REDACTED]"),
            "Diagnostic report & AppLogger automatically redact API keys and Bearer tokens"
        )

        // 18. Deep Unit & Bug-Regression Suite (LambDa 4.0.1 Audit)
        // 18a. Bug #1: Chained broken symlinks & symlink cycles must NEVER escape resolveSafePath
        let chainOutside = FileManager.default.temporaryDirectory.appending(path: "lambda-chain-out-\(UUID().uuidString)/evil.txt")
        let hop2 = secWS.appending(path: "hop2")
        let hop1 = secWS.appending(path: "hop1")
        let cycA = secWS.appending(path: "cycA")
        let cycB = secWS.appending(path: "cycB")
        try? FileManager.default.createSymbolicLink(at: hop2, withDestinationURL: chainOutside)
        try? FileManager.default.createSymbolicLink(atPath: hop1.path, withDestinationPath: "hop2")
        try? FileManager.default.createSymbolicLink(atPath: cycA.path, withDestinationPath: "cycB")
        try? FileManager.default.createSymbolicLink(atPath: cycB.path, withDestinationPath: "cycA")
        let chainedBlocked = (try? WorkspaceTools.resolveSafePath("hop1", root: secWS)) == nil
        let cycleBlocked = (try? WorkspaceTools.resolveSafePath("cycA", root: secWS)) == nil
        check(chainedBlocked && cycleBlocked, "resolveSafePath blocks chained broken symlinks and symlink loops cleanly")

        // 18b. Bug #3: ANSIRenderer.strip strips OSC titles, private CSI (?25l, ?2004h), SGR & CR
        let dirtyANSI = "\u{001B}]0;Window Title\u{0007}\u{001B}[?2004h\u{001B}[?25l\u{001B}[32mPASS\u{001B}[0m\r\nDone\r"
        let strippedANSI = ANSIRenderer.strip(dirtyANSI)
        check(strippedANSI == "PASS\nDone", "ANSIRenderer.strip removes OSC titles, private-mode CSI codes, SGR colors, and CR")

        // 18c. Bug #4: WebResearch.extractHTTPSURLs preserves balanced Wikipedia parentheses inside prose parens
        let wikiPrompt = "Check (see https://en.wikipedia.org/wiki/Swift_(programming_language)). Also https://example.com/test!"
        let extractedWiki = WebResearch.extractHTTPSURLs(from: wikiPrompt)
        check(
            extractedWiki == ["https://en.wikipedia.org/wiki/Swift_(programming_language)", "https://example.com/test"],
            "WebResearch.extractHTTPSURLs preserves balanced parentheses in Wikipedia URLs while stripping outer punctuation"
        )

        // 18d. Bug #5: SyntaxHighlighter keeps #, /*, and -- inside string literals string-colored (not gray comments)
        let pyHex = "color = \"#ff0000\" # real py comment"
        let pyHL = SyntaxHighlighter.highlight(pyHex, language: "python")
        let pyQuoteColor = pyHL.range(of: "\"#ff0000\"").flatMap { pyHL[$0].appKit.foregroundColor }
        let pyHashColor = pyHL.range(of: "#ff0000").flatMap { pyHL[$0].appKit.foregroundColor }
        let pyCommentColor = pyHL.range(of: "real py comment").flatMap { pyHL[$0].appKit.foregroundColor }
        check(pyQuoteColor != nil && pyQuoteColor == pyHashColor && pyHashColor != pyCommentColor, "SyntaxHighlighter keeps Python # inside strings string-colored while coloring real # comments")

        let sqlStr = "SELECT 'keep -- literal' -- real sql comment"
        let sqlHL = SyntaxHighlighter.highlight(sqlStr, language: "sql")
        let sqlLitColor = sqlHL.range(of: "keep").flatMap { sqlHL[$0].appKit.foregroundColor }
        let sqlDashColor = sqlHL.range(of: "-- literal").flatMap { sqlHL[$0].appKit.foregroundColor }
        let sqlCommColor = sqlHL.range(of: "real sql comment").flatMap { sqlHL[$0].appKit.foregroundColor }
        check(sqlLitColor != nil && sqlLitColor == sqlDashColor && sqlDashColor != sqlCommColor, "SyntaxHighlighter keeps SQL -- inside single-quoted string literals")

        let blockInStr = "let g = \"a /* inside */ b\" /* real block */"
        let swiftHL = SyntaxHighlighter.highlight(blockInStr, language: "swift")
        let swStrColor = swiftHL.range(of: "\"a").flatMap { swiftHL[$0].appKit.foregroundColor }
        let swInsideColor = swiftHL.range(of: "/* inside */").flatMap { swiftHL[$0].appKit.foregroundColor }
        let swRealCommColor = swiftHL.range(of: "real block").flatMap { swiftHL[$0].appKit.foregroundColor }
        check(swStrColor != nil && swStrColor == swInsideColor && swInsideColor != swRealCommColor, "SyntaxHighlighter keeps /* */ inside string literals string-colored")

        // 18e. Bug #6: MarkdownParser H5/H6 headings, ___ paragraph termination, ~~~ fences & filename inference
        let edgeMD = """
        Intro line
        ___
        ##### Level Five
        ###### Level Six
        ~~~swift:Demo.swift
        let x = 1
        ~~~
        ```python
        # helper.py
        print(42)
        ```
        """
        let edgeBlocks = MarkdownParser.parse(edgeMD)
        let hasH5 = edgeBlocks.contains { if case .heading(5, "Level Five", _) = $0 { return true }; return false }
        let hasH6 = edgeBlocks.contains { if case .heading(6, "Level Six", _) = $0 { return true }; return false }
        let hasDiv = edgeBlocks.contains { if case .divider = $0 { return true }; return false }
        let extractedEdgeCodes = MarkdownParser.extractCodeBlocks(from: edgeMD)
        check(
            hasH5 && hasH6 && hasDiv && extractedEdgeCodes.count == 2 && extractedEdgeCodes[0].filename == "Demo.swift" && extractedEdgeCodes[1].filename == "helper.py",
            "MarkdownParser handles H5/H6 headings, ___ dividers after paragraphs, ~~~ fences, and filename inference"
        )

        // 18f. Bug #7: SpeechReader.cleanForSpeech strips code blocks & markdown links cleanly
        let speechClean = SpeechReader.cleanForSpeech("## Title\nSee [Swift Docs](https://swift.org/docs#intro_1) and:\n```swift\nlet a = 1\n```")
        check(
            speechClean.contains("Title") && speechClean.contains("Swift Docs") && !speechClean.contains("https://swift.org") && speechClean.contains("code snippet") && !speechClean.contains("let a = 1"),
            "SpeechReader.cleanForSpeech replaces code blocks and keeps link text without reading raw URLs"
        )

        // 18g. Bug #8: AgentBrowser textFallback resolves Amazon opacity:0 aria-labelledby controls WITHOUT element_id
        let amazonTextHTML = """
        <!doctype html><html><head><title>Amazon Order</title></head><body>
        <span class="a-button"><input class="a-button-input" type="submit" style="opacity:0;width:150px;height:32px;" aria-labelledby="lbl-ret" onclick="document.getElementById('res').innerText='TEXT_FALLBACK_OK'"><span id="lbl-ret">Return or replace items</span></span>
        <div id="res">WAIT</div>
        </body></html>
        """
        await testBrowser.loadHTMLForTesting(amazonTextHTML)
        _ = await testBrowser.inspectCurrentPage()
        let textFallbackClick = await testBrowser.clickElement(elementID: nil, textFallback: "Return or replace items", bypassApprovalForTests: true)
        check(textFallbackClick.ok && textFallbackClick.output.contains("TEXT_FALLBACK_OK"), "AgentBrowser textFallback resolves Amazon aria-labelledby opacity:0 buttons cleanly")

        // 18h. Bug #13: AppUpdater.compareVersions handles semver prereleases & build metadata accurately
        check(
            AppUpdater.compareVersions("4.0-rc1", "4.0") == .orderedAscending
                && AppUpdater.compareVersions("4.0", "4.0-beta.2") == .orderedDescending
                && AppUpdater.compareVersions("4.0-alpha", "4.0-beta") == .orderedAscending
                && AppUpdater.compareVersions("v4.0+build21", "4.0.0") == .orderedSame
                && AppUpdater.compareVersions("4.0.1", "4.0") == .orderedDescending,
            "AppUpdater.compareVersions handles prerelease tags and build metadata per semver"
        )

        // 18i. UnifiedDiff edge cases: identical, pure add, pure delete, multi-hunk, and large-file guard
        let noDiff = UnifiedDiff.compute(old: "a\nb", new: "a\nb", path: "f.txt")
        let addDiff = UnifiedDiff.compute(old: "", new: "line1\nline2", path: "new.txt")
        let delDiff = UnifiedDiff.compute(old: "line1\nline2", new: "", path: "old.txt")
        let bigOld = (1...700).map { "old\($0)" }.joined(separator: "\n")
        let bigNew = (1...700).map { "new\($0)" }.joined(separator: "\n")
        let bigDiff = UnifiedDiff.compute(old: bigOld, new: bigNew, path: "huge.txt")
        check(
            noDiff.addedLines == 0 && noDiff.removedLines == 0
                && addDiff.addedLines == 2 && addDiff.removedLines == 0
                && delDiff.addedLines == 0 && delDiff.removedLines == 2
                && bigDiff.unifiedDiff.contains("more lines"),
            "UnifiedDiff handles identical, pure-add, pure-delete, and large-file O(N*M) guard cleanly"
        )

        // 18j. WorkspaceTools edge cases: edit_file ambiguous vs replace_all, read_file binary/slicing/OOB, write_file nested dirs + revert delete
        let unitWS = FileManager.default.temporaryDirectory.appending(path: "lambda-unitws-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: unitWS, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: unitWS) }

        try "dup\nkeep\ndup\nend\n".write(to: unitWS.appending(path: "dup.txt"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]).write(to: unitWS.appending(path: "img.bin"))

        let ambEdit = WorkspaceTools.prepareToolCall(id: "e1", name: "edit_file", arguments: ["path": "dup.txt", "old_text": "dup", "new_text": "one"], workspaceRoot: unitWS, autoApproveEdits: true)
        let allEdit = WorkspaceTools.prepareToolCall(id: "e2", name: "edit_file", arguments: ["path": "dup.txt", "old_text": "dup", "new_text": "one", "replace_all": true], workspaceRoot: unitWS, autoApproveEdits: true)
        check(ambEdit.activity.status == .failed && ambEdit.activity.output.contains("matched 2") && allEdit.pendingNewContent == "one\nkeep\none\nend\n", "edit_file rejects ambiguous snippets unless replace_all=true")

        let binRead = WorkspaceTools.prepareToolCall(id: "r1", name: "read_file", arguments: ["path": "img.bin"], workspaceRoot: unitWS, autoApproveEdits: true)
        let sliceRead = WorkspaceTools.prepareToolCall(id: "r2", name: "read_file", arguments: ["path": "dup.txt", "start_line": 2, "end_line": 3], workspaceRoot: unitWS, autoApproveEdits: true)
        let oobRead = WorkspaceTools.prepareToolCall(id: "r3", name: "read_file", arguments: ["path": "dup.txt", "start_line": 99], workspaceRoot: unitWS, autoApproveEdits: true)
        check(
            binRead.activity.status == .failed && binRead.activity.output.contains("binary")
                && sliceRead.activity.output.contains("keep") && !sliceRead.activity.output.contains("end")
                && oobRead.activity.output.contains("has only"),
            "read_file rejects binary files, honors line slices, and reports out-of-range start_line cleanly"
        )

        let nestedWrite = WorkspaceTools.prepareToolCall(id: "w1", name: "write_file", arguments: ["path": "nested/dir/hello.txt", "content": "hi\n"], workspaceRoot: unitWS, autoApproveEdits: true)
        try WorkspaceTools.commitFileWrite(targetURL: nestedWrite.targetURL!, content: nestedWrite.pendingNewContent!)
        let createdPath = unitWS.appending(path: "nested/dir/hello.txt").path
        let existedBeforeRevert = FileManager.default.fileExists(atPath: createdPath)
        try WorkspaceTools.revertFileEdit(activity: nestedWrite.activity, workspaceRoot: unitWS)
        check(existedBeforeRevert && !FileManager.default.fileExists(atPath: createdPath), "write_file creates nested directories and revertFileEdit removes newly created files cleanly")

        // 18k. Multi-language RepoMap indexing (Swift, Python, TypeScript, Rust, Go)
        try "class PyService:\n    async def fetch_data(self):\n        pass\n".write(to: unitWS.appending(path: "svc.py"), atomically: true, encoding: .utf8)
        try "export interface UserDTO {}\nexport async function loadUser() {}\n".write(to: unitWS.appending(path: "user.ts"), atomically: true, encoding: .utf8)
        try "pub struct Engine {}\npub async fn start_engine() {}\n".write(to: unitWS.appending(path: "eng.rs"), atomically: true, encoding: .utf8)
        try "type Server struct {}\nfunc (s *Server) HandleReq() {}\n".write(to: unitWS.appending(path: "srv.go"), atomically: true, encoding: .utf8)
        let multiMap = RepoMap.build(in: unitWS)
        check(
            RepoMap.search(query: "fetch_data", in: multiMap).contains("svc.py:2")
                && RepoMap.search(query: "UserDTO", in: multiMap).contains("user.ts:1")
                && RepoMap.search(query: "start_engine", in: multiMap).contains("eng.rs:2")
                && RepoMap.search(query: "HandleReq", in: multiMap).contains("srv.go:2")
                && RepoMap.search(query: "   ", in: multiMap).contains("Empty symbol query"),
            "RepoMap indexes Python, TypeScript, Rust, and Go symbols accurately"
        )

        // 18l. CloudClient.convertMessagesToOpenAI normalization: drops orphaned tool messages & avoids NSNull
        let dirtyMsgs: [[String: Any]] = [
            ["role": "system", "content": "sys"],
            ["role": "tool", "tool_call_id": "orphan_1", "content": "should be dropped"],
            ["role": "assistant", "content": "", "tool_calls": [["id": "", "function": ["name": "read_file", "arguments": ["path": "a.swift"]]]]],
            ["role": "tool", "tool_call_id": "", "content": "file body"],
            ["role": "user", "content": "describe", "images": ["QUJD"]]
        ]
        let normalizedOAI = CloudClient.convertMessagesToOpenAI(dirtyMsgs)
        let hasOrphan = normalizedOAI.contains { ($0["tool_call_id"] as? String) == "orphan_1" }
        let assistantNorm = normalizedOAI.first { ($0["role"] as? String) == "assistant" }
        let toolNorm = normalizedOAI.first { ($0["role"] as? String) == "tool" }
        let userParts = (normalizedOAI.last?["content"] as? [[String: Any]]) ?? []
        check(
            !hasOrphan
                && (assistantNorm?["content"] as? String) == ""
                && !((toolNorm?["tool_call_id"] as? String) ?? "").isEmpty
                && userParts.count == 2,
            "CloudClient.convertMessagesToOpenAI drops orphaned tool messages, normalizes tool_call_id, avoids NSNull, and encodes vision parts"
        )

        // 18m. Desk.buildBaseTranscript token budgeting & multibyte UTF-8 truncation + slash commands & fallback model
        let dUnit = Desk()
        let longEmoji = String(repeating: "🐑λ🚀", count: 400)
        let histMsgs = [
            Message(role: "user", content: String(repeating: "old turn ", count: 250)),
            Message(role: "assistant", content: String(repeating: "old reply ", count: 250)),
            Message(role: "user", content: longEmoji)
        ]
        let budgeted = dUnit.buildBaseTranscript(
            messages: histMsgs, pages: [], modelName: "gemma4:12b", isFast: false,
            persona: .codingAgent, customInstructions: "", workspaceRoot: nil,
            useTools: true, allowWebTools: true, toolSchemas: AgentBrowserController.toolSchemas,
            maxContextTokens: 2048, maxBytes: 1200
        )
        let latestContent = (budgeted.last?["content"] as? String) ?? ""
        check(
            budgeted.first?["role"] as? String == "system"
                && budgeted.count == 2 // older turns pruned under tight budget, system + latest preserved
                && latestContent.utf8.count <= 1200,
            "Desk.buildBaseTranscript reserves system+schema budget, prunes older turns, and safely clamps multibyte UTF-8"
        )

        check(dUnit.nextFallbackModel()?.id != dUnit.selectedModel && dUnit.nextFallbackModel() != nil, "Desk.nextFallbackModel selects a distinct ready model for 1-click retry")
        check(dUnit.tryHandleSlashCommand("/diff") && dUnit.inspectorTab == .changes, "Slash command /diff switches inspector tab to Diff")
        check(!dUnit.tryHandleSlashCommand("/review") && dUnit.prompt.contains("git diff"), "Slash command /review expands into review prompt and falls through to send")

        // 19. UI Responsiveness & Anti-Freeze Verification (v4.0.1)
        // 19a. MarkdownRenderCache avoids re-parsing & NSDataDetector allocation storms during typing/scrolling
        let heavyMD = (1...12).map { "### Section \($0)\n\nParagraph with **bold**, `code`, and https://example.com/page/\($0) plus [Docs](https://swift.org)." }.joined(separator: "\n\n")
        _ = MarkdownAttributedBuilder.buildProse(from: MarkdownParser.parse(heavyMD))
        let cacheStart = Date()
        for _ in 0..<100 {
            let blks = MarkdownParser.parse(heavyMD)
            _ = MarkdownAttributedBuilder.buildProse(from: blks)
        }
        let cacheElapsed = Date().timeIntervalSince(cacheStart)
        check(cacheElapsed < 0.25, "MarkdownRenderCache serves 100 repeated parses+builds in \(String(format: "%.3f", cacheElapsed))s (zero main-thread lag)")

        // 19b. Desk.currentChatArtifacts caching & invalidation when a new code block message arrives
        let dCache = Desk()
        dCache.start()
        dCache.chats[0].messages.append(Message(role: "assistant", content: "```swift\nlet first = 1\n```"))
        let artCount1 = dCache.currentChatArtifacts.count
        let artStart = Date()
        for _ in 0..<200 { _ = dCache.currentChatArtifacts.count }
        let artElapsed = Date().timeIntervalSince(artStart)
        dCache.chats[0].messages.append(Message(role: "assistant", content: "```python\nprint(2)\n```"))
        let artCount2 = dCache.currentChatArtifacts.count
        check(artCount1 == 1 && artCount2 == 2 && artElapsed < 0.10, "Desk.currentChatArtifacts caches O(1) across redraws (\(String(format: "%.3f", artElapsed))s/200) and invalidates on new messages")

        // 19c. AttachmentImageCache decodes & caches PNG image cleanly
        let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aRX0AAAAASUVORK5CYII=")!
        let imgRec = AttachmentRecord(name: "dot.png", imageBase64: tinyPNG.base64EncodedString())
        let img1 = AttachmentImageCache.shared.image(for: imgRec)
        let img2 = AttachmentImageCache.shared.image(for: imgRec)
        check(img1 != nil && img1 === img2, "AttachmentImageCache decodes once and returns cached NSImage instance on subsequent redraws")

        // 19d. Direct /usr/bin/git runner works cleanly without spawning login shells
        let directGitWS = FileManager.default.temporaryDirectory.appending(path: "lambda-directgit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directGitWS, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directGitWS) }
        _ = await WorkspaceTools.runShellCommand("git init -b main && git config user.email t@t.com && git config user.name T && echo v1 > a.txt && git add a.txt && git commit -m init && echo v2 > a.txt", in: directGitWS)
        let directBranch = await WorkspaceTools.gitBranch(in: directGitWS)
        let directChanges = await WorkspaceTools.gitChanges(in: directGitWS)
        check(directBranch == "main" && directChanges.count == 1 && directChanges[0].added == 1, "Direct /usr/bin/git runner reads gitBranch and gitChanges cleanly without login zsh overhead")

        // 20. LambDa 4.1 Inline Picture Studio & Rich Chat Elements
        // 20a. Drawing intent detection (handles typos like "draw parot", ignores code/diagram requests)
        check(
            VisualTools.detectDrawingRequest(in: "draw parot") != nil
                && VisualTools.detectDrawingRequest(in: "Please draw a colorful parrot on a branch") != nil
                && VisualTools.detectDrawingRequest(in: "paint me a sunset over mountains") != nil
                && VisualTools.detectDrawingRequest(in: "write python turtle code to draw a parrot") == nil
                && VisualTools.detectDrawingRequest(in: "make a mermaid flowchart of login") == nil
                && VisualTools.detectDrawingRequest(in: "create a bar chart of sales") == nil,
            "VisualTools.detectDrawingRequest detects natural picture requests (including typos) without hijacking code or diagram prompts"
        )

        // 20b. SVG sanitization removes XSS/external network vectors while keeping valid vector geometry
        let dirtySVG = """
        ```svg
        <svg viewBox="0 0 400 300" onclick="alert(1)">
          <script>fetch('https://evil.test')</script>
          <foreignObject><div>bad</div></foreignObject>
          <image href="https://evil.test/track.png" />
          <a xlink:href="javascript:alert(2)"><circle cx="200" cy="150" r="80" fill="#2ecc71"/></a>
        </svg>
        ```
        """
        let cleanSVG = VisualTools.sanitizeSVG(dirtySVG)
        check(
            cleanSVG.contains("xmlns=\"http://www.w3.org/2000/svg\"")
                && cleanSVG.contains("<circle")
                && !cleanSVG.lowercased().contains("<script")
                && !cleanSVG.lowercased().contains("<foreignobject")
                && !cleanSVG.lowercased().contains("onclick")
                && !cleanSVG.lowercased().contains("javascript:")
                && !cleanSVG.contains("https://evil.test"),
            "VisualTools.sanitizeSVG strips scripts, foreignObject, event handlers, javascript: URIs, and external URLs"
        )

        // 20c. Offline draw_picture renders a real PNG inline image record
        let sampleParrotSVG = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300">
          <defs>
            <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stop-color="#87CEEB"/><stop offset="100%" stop-color="#E0F7FA"/>
            </linearGradient>
          </defs>
          <rect width="400" height="300" fill="url(#sky)"/>
          <ellipse cx="200" cy="160" rx="55" ry="85" fill="#E53935"/>
          <ellipse cx="220" cy="175" rx="32" ry="60" fill="#1E88E5"/>
          <circle cx="195" cy="95" r="36" fill="#E53935"/>
          <circle cx="182" cy="88" r="7" fill="#111"/>
          <path d="M162,92 Q138,104 156,120 Q168,112 168,98 Z" fill="#FFB300"/>
          <rect x="80" y="232" width="240" height="16" rx="8" fill="#6D4C41"/>
        </svg>
        """
        let drawRes = await VisualTools.executeDrawPicture(title: "Test Parrot", svg: sampleParrotSVG, caption: "Offline vector parrot")
        let renderedImg = drawRes.record.flatMap { GeneratedImageCache.shared.image(for: $0) }
        check(
            drawRes.ok && drawRes.record != nil && renderedImg != nil && (renderedImg?.size.width ?? 0) >= 240,
            "VisualTools.executeDrawPicture renders offline SVG to a crisp cached PNG image (\(Int(renderedImg?.size.width ?? 0))x\(Int(renderedImg?.size.height ?? 0)))"
        )
        if let fname = drawRes.record?.imageFilename {
            try? FileManager.default.removeItem(at: AttachmentDiskStore.attachmentsDir.appending(path: fname))
        }

        // 20d. InlineChartSpec parsing
        let barJSON = #"{"type":"bar","title":"Language Speed","xLabel":"Language","yLabel":"Score","data":[{"label":"Rust","value":98},{"label":"Swift","value":92},{"label":"Python","value":35}]}"#
        let pieJSON = #"{"type":"donut","title":"Memory Split","data":[{"label":"Model","value":70},{"label":"KV Cache","value":30}]}"#
        let parsedBar = InlineChartSpec.parse(barJSON)
        let parsedPie = InlineChartSpec.parse(pieJSON)
        let parsedBad = InlineChartSpec.parse("{not valid json")
        check(
            parsedBar?.kind == "bar" && parsedBar?.points.count == 3 && parsedBar?.title == "Language Speed"
                && parsedPie?.kind == "donut" && parsedPie?.points.count == 2
                && parsedBad == nil,
            "InlineChartSpec.parse decodes bar/donut JSON chart specs cleanly and rejects malformed JSON"
        )

        // 20e. Offline MermaidRenderer (chained + cyclic flowchart TD/LR + sequenceDiagram + XML escaping)
        let flowSVG = MermaidRenderer.renderToSVG("""
        flowchart TD
            A[User Browser] -->|HTTPS| B{TLS Handshake} --> C(Encrypted Session)
            B -->|Invalid <script>| D[Blocked]
            C -->|Response| A
        """, darkMode: true)
        let flowDims: (width: Int, height: Int) = flowSVG.map { VisualTools.parseSVGDimensions($0) } ?? (width: 0, height: 0)
        let seqSVG = MermaidRenderer.renderToSVG("""
        sequenceDiagram
            Client->>Server: ClientHello
            Server-->>Client: Certificate & Key
        """, darkMode: false)
        check(
            flowSVG != nil && flowSVG!.contains("User Browser") && flowSVG!.contains("TLS Handshake") && flowSVG!.contains("Encrypted Session") && !flowSVG!.contains("<script>") && !flowSVG!.contains("-->")
                && flowDims.height > 150 && flowDims.height < 600
                && seqSVG != nil && seqSVG!.contains("ClientHello") && seqSVG!.contains("Server"),
            "MermaidRenderer renders chained & cyclic flowcharts (bounded height \(flowDims.width)x\(flowDims.height)) and sequence diagrams offline with safe XML escaping"
        )

        // 20f. Rich Markdown blocks (callouts, display/inline math, checklists, details) + price preservation
        let richMD = """
        > [!TIP]
        > Use **local models** for complete privacy.

        > [!WARNING]
        > Double-check destructive commands.

        $$
        E = mc^2 + \\frac{1}{2}mv^2
        $$

        Inline math $\\alpha + \\beta = \\pi$ costs $50 to $100 in textbooks.

        - [x] Draw pictures directly inside chat
        - [ ] Try offline vector mode

        <details>
        <summary>How it works</summary>
        All rendering runs locally inside LambDa.
        </details>
        """
        let richBlocks = MarkdownParser.parse(richMD)
        let hasTip = richBlocks.contains { if case .callout(.tip, let body, _) = $0 { return body.contains("local models") }; return false }
        let hasWarn = richBlocks.contains { if case .callout(.warning, _, _) = $0 { return true }; return false }
        let hasMath = richBlocks.contains { if case .math(let f, _) = $0 { return f.contains("mc^2") }; return false }
        let hasChecklist = richBlocks.contains { if case .checklist(let items, _) = $0 { return items.count == 2 && items[0].checked && !items[1].checked }; return false }
        let hasDetails = richBlocks.contains { if case .details(let sum, let body, _) = $0 { return sum == "How it works" && body.contains("locally") }; return false }
        let prettyFormula = MathFormatter.pretty(#"\frac{\alpha + \beta}{2} = \sqrt{x^2}"#)
        let renderedProse = MarkdownAttributedBuilder.buildProse(from: richBlocks).string
        check(
            hasTip && hasWarn && hasMath && hasChecklist && hasDetails
                && prettyFormula.contains("α") && prettyFormula.contains("√") && prettyFormula.contains("²")
                && renderedProse.contains("α + β = π") && renderedProse.contains("$50 to $100"),
            "MarkdownParser & MathFormatter support callouts, display/inline math, checklists, <details>, and preserve $50-$100 currency"
        )

        // 20g. ChatPersistenceActor offloads large generatedImages to external attachment files
        let genPersistDir = FileManager.default.temporaryDirectory.appending(path: "lambda-genpersist-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: genPersistDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: genPersistDir) }
        let bigB64 = String(repeating: "A", count: 16_000)
        let genRec = GeneratedImageRecord(title: "Big Pic", imageBase64: bigB64, width: 512, height: 512)
        let genChat = Chat(messages: [Message(role: "assistant", content: "Here is your picture!", generatedImages: [genRec])])
        try ChatPersistenceActor.persistSynchronously([genChat], directory: genPersistDir)
        let rawChatsJSON = try Data(contentsOf: genPersistDir.appending(path: "chats.json"))
        let reloadedGen = ChatPersistenceActor.loadWithBackupRecovery(from: genPersistDir).chats
        let reloadedPic = reloadedGen?.first?.messages.first?.generatedImages?.first
        check(
            rawChatsJSON.count < 4000
                && reloadedPic?.imageFilename != nil
                && reloadedPic?.imageBase64 == nil
                && reloadedPic?.resolvedImageBase64 == bigB64,
            "ChatPersistenceActor offloads >8KB generatedImages to disk so chats.json stays fast and compact"
        )
        if let fname = reloadedPic?.imageFilename {
            try? FileManager.default.removeItem(at: AttachmentDiskStore.attachmentsDir.appending(path: fname))
        }

        // 20h. ToolCallValidator accepts generate_image & draw_picture schemas cleanly
        let genValid = ToolCallValidator.validate(name: "generate_image", arguments: ["prompt": "a bright macaw parrot"], parseError: nil, schemas: VisualTools.toolSchemas)
        let genMissing = ToolCallValidator.validate(name: "generate_image", arguments: [:], parseError: nil, schemas: VisualTools.toolSchemas)
        let drawValid = ToolCallValidator.validate(name: "draw_picture", arguments: ["svg": "<svg viewBox=\"0 0 100 100\"></svg>"], parseError: nil, schemas: VisualTools.toolSchemas)
        check(
            genValid.isValid && !genMissing.isValid && drawValid.isValid,
            "ToolCallValidator validates generate_image and draw_picture arguments strictly"
        )

        // 21. LambDa 5.0 Power Suite Verification
        // 21a. Multi-tab AgentBrowser & Quick Bookmarks
        let tabBrowser = AgentBrowserController()
        let initialTabCount = tabBrowser.tabs.count
        let tab2 = tabBrowser.newTab(url: "https://example.com", switchTo: true)
        let listRes = tabBrowser.listTabsForAgent()
        tabBrowser.closeTab(id: tab2.id)
        check(
            initialTabCount == 1 && listRes.ok && listRes.output.contains("Open Browser Tabs (2)") && tabBrowser.tabs.count == 1 && !tabBrowser.bookmarks.isEmpty,
            "Multi-tab AgentBrowser creates, lists, switches, closes tabs, and loads Quick Bookmarks cleanly"
        )

        // 21b. Large Document Local BM25 RAG (exceeding maxSingleFileBytes without rejection!) + Space + Memory injection
        let ragDesk = Desk()
        ragDesk.start()
        ragDesk.addMemory("User prefers concise bullet points", category: .preference)
        ragDesk.createSpace(name: "Insurance", instructions: "Always cite exact policy sections.")
        let spaceID = ragDesk.spaces[0].id
        ragDesk.assignSpaceToCurrentChat(spaceID)
        var bigRows = ["Date,Category,Amount,Vendor"]
        for r in 1...800 {
            bigRows.append("2026-12-01,Utilities,\(r).50,PacificPower\(r)")
        }
        let bigCSVURL = FileManager.default.temporaryDirectory.appending(path: "lambda-big-\(UUID().uuidString).csv")
        try bigRows.joined(separator: "\n").write(to: bigCSVURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: bigCSVURL) }
        ragDesk.loadFile(bigCSVURL)
        let ragTranscript = ragDesk.buildBaseTranscript(
            messages: [Message(role: "user", content: "How much did we pay PacificPower777?")],
            pages: [], modelName: "gemma4:12b", isFast: false, persona: .everyday,
            customInstructions: "", workspaceRoot: nil, useTools: false, allowWebTools: false,
            maxContextTokens: 8192, maxBytes: 24_000
        )
        let ragSys = (ragTranscript.first?["content"] as? String) ?? ""
        let ragUser = (ragTranscript.last?["content"] as? String) ?? ""
        check(
            ragDesk.problem.isEmpty
                && (ragDesk.activeChat?.ragDocuments?.count ?? 0) == 1
                && ragSys.contains("User prefers concise bullet points")
                && ragSys.contains("Always cite exact policy sections.")
                && ragUser.contains("PacificPower777")
                && ragUser.contains("Date,Category,Amount,Vendor"),
            "Long CSV auto-indexes into offline BM25 RAG (zero byte-cap rejection) and injects Memory, Space & exact cited rows"
        )

        // 21c. Slash /remember, Live Context Meter & Smart Auto Router
        check(ragDesk.tryHandleSlashCommand("/remember Dog named Lamb") && ragDesk.memories.contains(where: { $0.text == "Dog named Lamb" }), "Slash /remember persists local memory item immediately")
        let ctxMeter = ragDesk.activeContextUsage
        check(ctxMeter.maxTokens >= 4096 && ctxMeter.usedTokens > 0 && ctxMeter.ratio >= 0 && ctxMeter.ratio <= 1.0, "Desk.activeContextUsage computes bounded live context fill telemetry")
        ragDesk.selectedModel = SmartModelRouter.autoModelID
        check(ragDesk.isUsingSmartAuto && ragDesk.activeModelDisplayName == "Auto (Smart)", "Smart Auto model mode activates cleanly in Desk")

        // 21d. Git Worktrees + Selective Hunk-by-Hunk Diff Revert on real git repository
        let proGitWS = FileManager.default.temporaryDirectory.appending(path: "lambda-gitpro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: proGitWS, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: proGitWS) }
        let baseFileContent = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try baseFileContent.write(to: proGitWS.appending(path: "sample.txt"), atomically: true, encoding: .utf8)
        _ = await WorkspaceTools.runShellCommand("git init -b main && git config user.email t@t.com && git config user.name T && git add sample.txt && git commit -m init", in: proGitWS)

        // Create & remove isolated worktree
        let wtCreate = GitProTools.createIsolatedWorktree(from: proGitWS, slug: "refactor-test")
        var wtOK = false
        if case .success(let created) = wtCreate {
            let listed = GitProTools.listWorktrees(in: proGitWS)
            let rmRes = GitProTools.removeWorktree(worktreeURL: created.worktreeURL, baseRepo: proGitWS)
            if case .success = rmRes {
                wtOK = listed.count >= 2 && created.branch.hasPrefix("lambda/refactor-test-")
            }
        }
        check(wtOK, "GitProTools creates, lists, and cleans up isolated git worktrees cleanly")

        // Edit two distant hunks (line 2 and line 19), then revert ONLY Hunk 2 while keeping Hunk 1!
        var lines20 = (1...20).map { "line \($0)" }
        lines20[1] = "line 2 EDITED"
        lines20[18] = "line 19 EDITED"
        try (lines20.joined(separator: "\n") + "\n").write(to: proGitWS.appending(path: "sample.txt"), atomically: true, encoding: .utf8)
        let twoHunkChanges = await WorkspaceTools.gitChanges(in: proGitWS)
        let parsedTwo = DiffHunkParser.parse(twoHunkChanges.first?.diff ?? "")
        var hunkRevertOK = false
        if parsedTwo.hunks.count == 2 {
            let patch2 = parsedTwo.patchForSingleHunk(parsedTwo.hunks[1])
            if case .success = GitProTools.revertHunk(patch: patch2, in: proGitWS) {
                let after = (try? String(contentsOf: proGitWS.appending(path: "sample.txt"), encoding: .utf8)) ?? ""
                hunkRevertOK = after.contains("line 2 EDITED") && !after.contains("line 19 EDITED") && after.contains("line 19\n")
            }
        }
        check(hunkRevertOK, "Selective Hunk-by-Hunk git revert restores Hunk 2 while preserving Hunk 1 untouched")

        // 21e. DocumentExportHelper HTML + PDF generation
        let exportHTML = DocumentExportHelper.markdownToHTML(title: "Recipe", markdown: "# Pasta\n\n> [!TIP]\n> Salt the water.\n\n- [x] Boil water")
        let pdfData = await DocumentExportHelper.renderHTMLToPDFData(exportHTML)
        check(
            exportHTML.contains("<h1>Pasta</h1>") && (pdfData?.prefix(5) == Data("%PDF-".utf8)),
            "DocumentExportHelper renders formatted Markdown to valid paginated PDF (\(pdfData?.count ?? 0) bytes)"
        )

        // 21f. Private iCloud Drive Conflict-Free LWW Sync round-trip
        let syncFolder = FileManager.default.temporaryDirectory.appending(path: "lambda-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: syncFolder) }
        let macChat = Chat(messages: [Message(role: "user", content: "Hello from Mac")], customTitle: "Mac Thread")
        let phoneChatID = UUID()
        let phoneBundle = LambDaSyncBundle(
            deviceName: "Wife iPhone",
            chats: [SyncedChatRecord(id: phoneChatID, customTitle: "iPhone Recipe", isPinned: true, updatedAt: Date(), messages: [SyncedMessageRecord(id: UUID(), role: "user", content: "Easy pasta?")])],
            memories: [MemoryItem(text: "No peanuts", category: .family)],
            routines: []
        )
        try FileManager.default.createDirectory(at: syncFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(phoneBundle).write(to: syncFolder.appending(path: "lambda-sync-v1.json"))
        let synced = try LambDaICloudSync.syncWithFolder(folder: syncFolder, localChats: [macChat], localMemories: [MemoryItem(text: "Uses SwiftUI", category: .work)], localRoutines: SavedRoutine.starterRoutines)
        check(
            synced.mergedChats.count == 2
                && synced.mergedChats.contains(where: { $0.id == phoneChatID && $0.customTitle == "iPhone Recipe" })
                && synced.mergedMemories.count == 2
                && synced.importedCount >= 1,
            "LambDaICloudSync merges Mac & iPhone chats and memories conflict-free without overwriting either side"
        )

        // 22. LambDa 6.0 Ecosystem, Hybrid Semantic RAG, Canvas Selection Diff & Everyday Mode Polish
        // 22a. Apple Calendar & Reminders tool schemas, validation & flexible date parsing
        let calValid = ToolCallValidator.validate(
            name: "calendar_create_event",
            arguments: ["title": "Dentist", "start_iso": "2026-12-26 14:30", "duration_minutes": 45],
            parseError: nil,
            schemas: AppleCalendarRemindersTools.toolSchemas
        )
        let remValid = ToolCallValidator.validate(
            name: "reminders_add",
            arguments: ["title": "Buy milk and eggs", "list_name": "Groceries"],
            parseError: nil,
            schemas: AppleCalendarRemindersTools.toolSchemas
        )
        let parsedLocalDate = AppleCalendarRemindersTools.parseFlexibleDate("2026-12-26 14:30")
        let parsedISODate = AppleCalendarRemindersTools.parseFlexibleDate("2026-12-26T22:30:00Z")
        check(
            AppleCalendarRemindersTools.toolSchemas.count == 4
                && AppleCalendarRemindersTools.writeToolNames == ["calendar_create_event", "reminders_add"]
                && calValid.isValid && remValid.isValid
                && parsedLocalDate != nil && parsedISODate != nil,
            "AppleCalendarRemindersTools exposes 4 validated EventKit tools with approval-gated writes and flexible date parsing"
        )

        // 22b. Audio Voice Memo extension detection
        check(
            AudioMemoTranscriber.isAudioFile(URL(fileURLWithPath: "/tmp/memo.m4a"))
                && AudioMemoTranscriber.isAudioFile(URL(fileURLWithPath: "/tmp/meeting.wav"))
                && !AudioMemoTranscriber.isAudioFile(URL(fileURLWithPath: "/tmp/doc.pdf")),
            "AudioMemoTranscriber accurately identifies supported voice memo & audio formats"
        )

        // 22c. Writing Canvas selection-only rewrite Accept/Reject diff & Undo/Redo version history
        let canvasDesk = Desk()
        canvasDesk.canvasContent = "Dear Mom,\n\nI am writing to inform you that dinner is at 6.\n\nLove, Trenton"
        let oldPhrase = "I am writing to inform you that dinner is at 6."
        let range = (canvasDesk.canvasContent as NSString).range(of: oldPhrase)
        canvasDesk.canvasPendingDiff = (original: oldPhrase, proposed: "Just a quick note — dinner is ready at 6!", range: range)
        canvasDesk.acceptCanvasPendingDiff()
        let afterAccept = canvasDesk.canvasContent
        canvasDesk.undoCanvasEdit()
        let afterUndo = canvasDesk.canvasContent
        canvasDesk.redoCanvasEdit()
        let afterRedo = canvasDesk.canvasContent
        check(
            afterAccept.contains("Dear Mom,") && afterAccept.contains("Just a quick note — dinner is ready at 6!") && afterAccept.contains("Love, Trenton")
                && afterUndo.contains(oldPhrase)
                && afterRedo == afterAccept
                && canvasDesk.canvasPendingDiff == nil,
            "Writing Canvas applies surgical selection-only Accept/Reject diffs with full Undo/Redo version history"
        )

        // 22d. Everyday Mode workbench cleanup & backward-compatible onboarding decode
        canvasDesk.settings.experienceMode = .code
        canvasDesk.inspectorTab = .changes
        canvasDesk.compareMode = true
        canvasDesk.toggleExperienceMode()
        let upgradedV6Settings = try JSONDecoder().decode(AppSettings.self, from: Data("{\"selectedModel\":\"gemma4:12b\"}".utf8))
        let freshSettings = AppSettings()
        check(
            canvasDesk.settings.experienceMode == .everyday
                && canvasDesk.inspectorTab == .browser
                && !canvasDesk.compareMode
                && upgradedV6Settings.hasCompletedOnboarding == true
                && freshSettings.hasCompletedOnboarding == false,
            "Everyday Mode hides coding tabs cleanly and onboarding shows for fresh installs without interrupting upgrades"
        )

        // 22e. Hybrid Semantic + BM25 RAG conceptual zero-word-overlap recall on macOS
        let semPages: [(page: Int?, text: String)] = [
            (1, "Monthly water billing and municipal sanitation schedules."),
            (2, "Domestic canine companions and household pets are permitted with a small deposit."),
            (3, "Garage gate transmitters and guest vehicle parking permits.")
        ]
        let semDoc = IndexedDocument(name: "Lease.pdf", pageCount: 3, totalChars: 240, chunks: DocumentRAG.chunkPages(semPages, sourceName: "Lease.pdf"))
        let semHits = DocumentRAG.search(query: "Can I bring my dog?", in: [semDoc], topK: 2)
        check(semHits.first?.chunk.pageNumber == 2, "Hybrid Semantic + BM25 RAG finds conceptual pet/dog clause with zero exact word overlap")

        // 23. LambDa 7.0 Parallel Sub-Agents, Real Model Benchmarks, Auto-Idle RAM Reclaim & System Handoff
        // 23a. delegate_subtasks schema validation & task parser cap (max 4)
        let rawSubArgs: [String: Any] = [
            "tasks": [
                ["role": "Pricing Analyst", "prompt": "Compare M4 Air vs Pro price", "use_web": true],
                ["role": "Battery Tester", "prompt": "Compare battery life", "use_web": false],
                ["role": "Portability", "prompt": "Compare weight", "use_web": false],
                ["role": "Display", "prompt": "Compare screens", "use_web": false],
                ["role": "Overflow Ignored", "prompt": "Should be capped at 4", "use_web": false]
            ]
        ]
        let subVal = ToolCallValidator.validate(name: SubAgentOrchestrator.toolName, arguments: rawSubArgs, parseError: nil, schemas: [SubAgentOrchestrator.toolSchema])
        let parsedSubTasks = SubAgentOrchestrator.parseTasks(from: rawSubArgs)
        check(
            subVal.isValid && parsedSubTasks.count == 4 && parsedSubTasks[0].role == "Pricing Analyst" && parsedSubTasks[0].useWeb,
            "SubAgentOrchestrator validates delegate_subtasks schema and caps tasks cleanly at 4"
        )

        // 23b. ModelBenchmarkStore persistence + speed-weighted SmartModelRouter candidates
        let benchDesk = Desk()
        benchDesk.ollamaOnline = true
        benchDesk.installedModels = [
            InstalledModel(name: "gemma4:12b", sizeBytes: 7_700_000_000, parameterSize: "12B", quantization: "nvfp4", family: "gemma4", runner: "mlx", capabilities: ["completion", "tools", "vision"], contextLength: 32768),
            InstalledModel(name: "qwen3:4b", sizeBytes: 2_500_000_000, parameterSize: "4B", quantization: "Q4_K_M", family: "qwen3", runner: "ggml", capabilities: ["completion", "tools"], contextLength: 32768)
        ]
        benchDesk.modelBenchmarks = [
            "gemma4:12b": ModelBenchmarkRecord(modelID: "gemma4:12b", ttftMs: 420, tokensPerSecond: 36.5, outputTokens: 60),
            "qwen3:4b": ModelBenchmarkRecord(modelID: "qwen3:4b", ttftMs: 140, tokensPerSecond: 78.2, outputTokens: 60)
        ]
        ModelBenchmarkStore.save(benchDesk.modelBenchmarks)
        let reloadedBench = ModelBenchmarkStore.load()
        let routedCandidates = benchDesk.buildRoutingCandidates()
        let quickChoice = SmartModelRouter.chooseModel(
            prompt: "What is the capital of Japan?",
            hasImages: false,
            hasWorkspace: false,
            estimatedPromptTokens: 20,
            prefersCodeMode: false,
            allowCloudFallback: false,
            candidates: routedCandidates
        )
        check(
            reloadedBench["qwen3:4b"]?.tokensPerSecond == 78.2
                && routedCandidates.first(where: { $0.id == "qwen3:4b" })?.measuredTPS == 78.2
                && quickChoice?.modelID == "qwen3:4b"
                && (quickChoice?.reason.contains("78 tok/s") ?? false),
            "ModelBenchmarkStore persists speeds and feeds measured tok/s into SmartModelRouter"
        )

        // 23c. Auto-Idle RAM Reclaim logic (respects Off, active runs, and elapsed timeout)
        benchDesk.runningModels = [RunningModel(name: "gemma4:12b", sizeVRAM: 7_700_000_000, contextLength: 8192)]
        benchDesk.settings.idleUnloadMinutes = 5
        benchDesk.lastLocalModelTurnEndedAt = Date().addingTimeInterval(-120) // only 2m idle -> keep loaded
        let tooSoon = benchDesk.shouldAutoUnloadIdleModels()
        benchDesk.lastLocalModelTurnEndedAt = Date().addingTimeInterval(-360) // 6m idle -> unload!
        let readyToUnload = benchDesk.shouldAutoUnloadIdleModels()
        benchDesk.settings.idleUnloadMinutes = 0 // Off -> never auto-unload
        let disabledUnload = benchDesk.shouldAutoUnloadIdleModels()
        check(
            !tooSoon && readyToUnload && !disabledUnload,
            "Auto-Idle RAM Reclaim unloads local models only after configured inactivity threshold"
        )

        // 23d. AppSettings backward-compatible decode defaults idleUnloadMinutes = 5
        let v7Settings = try JSONDecoder().decode(AppSettings.self, from: Data("{\"selectedModel\":\"gemma4:12b\"}".utf8))
        check(v7Settings.idleUnloadMinutes == 5, "AppSettings decodes existing configs cleanly with default 5-minute idle RAM unload")

        // 23e. Cross-platform lambda:// deep-link parser & Message.subAgentRuns persistence
        let builtShareURL = LambDaDeepLinkParser.buildShareURL(text: "Explain this article", urlString: "https://example.org/news", title: "News", autoSend: true)
        let parsedShare = builtShareURL.flatMap { LambDaDeepLinkParser.parse($0) }
        let msgWithSub = Message(
            role: "assistant",
            content: "Unified answer",
            subAgentRuns: [SubAgentRunRecord(role: "Researcher", prompt: "Find facts", status: .completed, output: "Found 3 facts", durationSeconds: 1.8, usedWeb: true)]
        )
        let msgRoundTrip = try JSONDecoder().decode(Message.self, from: try JSONEncoder().encode(msgWithSub))
        check(
            parsedShare?.autoSend == true
                && (parsedShare?.prompt.contains("https://example.org/news") ?? false)
                && msgRoundTrip.subAgentRuns?.first?.role == "Researcher"
                && msgRoundTrip.subAgentRuns?.first?.usedWeb == true,
            "LambDaDeepLinkParser handoff URLs and Message.subAgentRuns persist cleanly across sessions"
        )

        // 23f. /parallel slash command handling
        let slashDesk = Desk()
        slashDesk.prompt = "/parallel Compare Swift Actors vs DispatchQueue"
        let handledBare = slashDesk.tryHandleSlashCommand("/parallel")
        let handledWithGoal = slashDesk.tryHandleSlashCommand("/parallel Compare Swift Actors vs DispatchQueue")
        check(
            handledBare == true && slashDesk.problem.contains("Usage: /parallel")
                && handledWithGoal == false && slashDesk.prompt == "Compare Swift Actors vs DispatchQueue",
            "/parallel slash command validates empty input and arms Parallel Sub-Agents mode cleanly"
        )

        print("CodingQA Total", count, "failures", errors)
        if errors > 0 { exit(1) }
    }
}
