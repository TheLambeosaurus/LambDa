import Foundation
import PDFKit
import AppKit

// MARK: - 1. Universal Long Document Importer (PDF Page-by-Page, DOCX, CSV, RTF, TXT -> Local BM25 RAG)

enum DocumentImporter {
    /// Extracts structured page-aware text and chunks from large PDFs, Word `.docx`, `.csv`, `.rtf`, or text files without hitting prompt limits.
    static func importDocument(from url: URL) -> IndexedDocument? {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { return nil }
            var pages: [(page: Int?, text: String)] = []
            var totalChars = 0
            for idx in 0..<min(pdf.pageCount, 400) {
                if let pageText = pdf.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !pageText.isEmpty {
                    pages.append((page: idx + 1, text: pageText))
                    totalChars += pageText.count
                }
            }
            guard !pages.isEmpty else { return nil }
            let chunks = DocumentRAG.chunkPages(pages, sourceName: name)
            return IndexedDocument(
                name: name,
                sourcePath: url.path,
                pageCount: pdf.pageCount,
                totalChars: totalChars,
                chunks: chunks
            )
        }

        if ext == "docx" {
            if let text = extractDocxText(from: url), !text.isEmpty {
                return DocumentRAG.indexPlainText(text, sourceName: name, sourcePath: url.path)
            }
            return nil
        }

        if ext == "rtf" || ext == "rtfd" {
            if let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                let text = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return DocumentRAG.indexPlainText(text, sourceName: name, sourcePath: url.path)
                }
            }
        }

        if let data = try? Data(contentsOf: url),
           data.count <= 25_000_000,
           let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return DocumentRAG.indexPlainText(trimmed, sourceName: name, sourcePath: url.path)
        }
        return nil
    }

    static func extractDocxText(from url: URL) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", url.path, "word/document.xml"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, var xml = String(data: data, encoding: .utf8), !xml.isEmpty else { return nil }
            xml = xml.replacingOccurrences(of: "</w:p>", with: "\n\n")
            xml = xml.replacingOccurrences(of: "<w:br[^>]*/>", with: "\n", options: .regularExpression)
            xml = xml.replacingOccurrences(of: "<w:tab[^>]*/>", with: "\t", options: .regularExpression)
            xml = xml.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            xml = xml
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&apos;", with: "'")
            return xml.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}

// MARK: - 2. Local Persistence for Memories, Spaces, Routines & Private iCloud Drive Sync

enum KnowledgeStore {
    static var memoriesURL: URL { dataFolder.appending(path: "memories.json") }
    static var spacesURL: URL { dataFolder.appending(path: "spaces.json") }
    static var routinesURL: URL { dataFolder.appending(path: "routines.json") }
    static var bookmarksURL: URL { dataFolder.appending(path: "bookmarks.json") }

    static func loadMemories() -> [MemoryItem] {
        guard let data = try? Data(contentsOf: memoriesURL),
              let list = try? JSONDecoder().decode([MemoryItem].self, from: data) else { return [] }
        return list
    }

    static func saveMemories(_ items: [MemoryItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: memoriesURL, options: .atomic)
    }

    static func loadSpaces() -> [SpaceCollection] {
        guard let data = try? Data(contentsOf: spacesURL),
              let list = try? JSONDecoder().decode([SpaceCollection].self, from: data) else { return [] }
        return list
    }

    static func saveSpaces(_ items: [SpaceCollection]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: spacesURL, options: .atomic)
    }

    static func loadRoutines() -> [SavedRoutine] {
        if let data = try? Data(contentsOf: routinesURL),
           let list = try? JSONDecoder().decode([SavedRoutine].self, from: data) {
            return list
        }
        return SavedRoutine.starterRoutines
    }

    static func saveRoutines(_ items: [SavedRoutine]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: routinesURL, options: .atomic)
    }
}

/// Private zero-server sync via the user's own iCloud Drive folder (`~/Library/Mobile Documents/com~apple~CloudDocs/LambDa/sync.json`)
/// with conflict-free LWW merge so Mac and iPhone share chats, memories, and routines seamlessly.
enum LambDaICloudSync {
    static var iCloudDriveFolder: URL? {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: base.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return base.appending(path: "LambDa")
    }

    static var syncFileURL: URL? {
        iCloudDriveFolder?.appending(path: "lambda-sync-v1.json")
    }

    static var isAvailable: Bool { iCloudDriveFolder != nil }

    static func exportBundle(chats: [Chat], memories: [MemoryItem], routines: [SavedRoutine]) -> LambDaSyncBundle {
        let syncedChats: [SyncedChatRecord] = chats.prefix(80).map { c in
            SyncedChatRecord(
                id: c.id,
                customTitle: c.customTitle,
                isPinned: c.isPinned,
                updatedAt: c.updatedAt,
                messages: c.messages.map { m in
                    SyncedMessageRecord(
                        id: m.id,
                        role: m.role,
                        content: m.content,
                        thinking: m.thinking,
                        modelName: m.modelName,
                        createdAt: m.createdAt ?? c.updatedAt
                    )
                }
            )
        }
        let host = Host.current().localizedName ?? "Mac"
        return LambDaSyncBundle(deviceName: host, chats: syncedChats, memories: memories, routines: routines)
    }

    static func syncWithFolder(
        folder: URL,
        localChats: [Chat],
        localMemories: [MemoryItem],
        localRoutines: [SavedRoutine]
    ) throws -> (mergedChats: [Chat], mergedMemories: [MemoryItem], mergedRoutines: [SavedRoutine], importedCount: Int) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appending(path: "lambda-sync-v1.json")
        let localBundle = exportBundle(chats: localChats, memories: localMemories, routines: localRoutines)

        var remoteBundle: LambDaSyncBundle? = nil
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(LambDaSyncBundle.self, from: data) {
            remoteBundle = decoded
        }

        let mergedSyncChats = SyncMergeEngine.mergeChats(local: localBundle.chats, remote: remoteBundle?.chats ?? [])
        let mergedMemories = SyncMergeEngine.mergeMemories(local: localMemories, remote: remoteBundle?.memories ?? [])
        let mergedRoutines = SyncMergeEngine.mergeRoutines(local: localRoutines, remote: remoteBundle?.routines ?? [])

        // Reconcile back onto full local macOS Chat objects (preserving local attachments/workspace/generatedImages)
        var localByID: [UUID: Chat] = Dictionary(uniqueKeysWithValues: localChats.map { ($0.id, $0) })
        var importedCount = 0
        for sc in mergedSyncChats {
            if let existing = localByID[sc.id] {
                if sc.updatedAt > existing.updatedAt && sc.messages.count >= existing.messages.count {
                    var updated = existing
                    updated.customTitle = sc.customTitle ?? existing.customTitle
                    updated.isPinned = sc.isPinned
                    updated.updatedAt = sc.updatedAt
                    // Append any new messages from iPhone that aren't already in local Mac chat
                    let existingIDs = Set(existing.messages.map(\.id))
                    let newMsgs = sc.messages.filter { !existingIDs.contains($0.id) }.map { sm in
                        Message(id: sm.id, role: sm.role, content: sm.content, thinking: sm.thinking, modelName: sm.modelName, createdAt: sm.createdAt)
                    }
                    if !newMsgs.isEmpty {
                        updated.messages.append(contentsOf: newMsgs)
                        importedCount += 1
                    }
                    localByID[sc.id] = updated
                }
            } else {
                let newChat = Chat(
                    id: sc.id,
                    messages: sc.messages.map { sm in
                        Message(id: sm.id, role: sm.role, content: sm.content, thinking: sm.thinking, modelName: sm.modelName, createdAt: sm.createdAt)
                    },
                    customTitle: sc.customTitle,
                    isPinned: sc.isPinned,
                    createdAt: sc.messages.first?.createdAt ?? sc.updatedAt,
                    updatedAt: sc.updatedAt
                )
                localByID[sc.id] = newChat
                importedCount += 1
            }
        }

        let finalChats = localByID.values.sorted { $0.updatedAt > $1.updatedAt }
        let outBundle = exportBundle(chats: finalChats, memories: mergedMemories, routines: mergedRoutines)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        let outData = try enc.encode(outBundle)
        try outData.write(to: fileURL, options: .atomic)
        return (finalChats, mergedMemories, mergedRoutines, importedCount)
    }
}

// MARK: - 3. Bonjour LAN Discovery Broadcaster (So Wife's iPhone Auto-Discovers Home Mac Ollama in 1 Tap!)

@MainActor
final class BonjourOllamaBroadcaster: NSObject, NetServiceDelegate {
    static let shared = BonjourOllamaBroadcaster()
    private var service: NetService?
    @Published var isAdvertising = false

    func start(ollamaBaseURL: String) {
        stop()
        let parsed = URL(string: ollamaBaseURL)
        let port = Int32(parsed?.port ?? 11434)
        let hostLabel = Host.current().localizedName ?? "LambDa Mac"
        let svc = NetService(domain: "local.", type: "_lambda-ollama._tcp.", name: hostLabel, port: port)
        let txt: [String: Data] = [
            "port": Data("\(port)".utf8),
            "app": Data("LambDa".utf8),
            "version": Data(AppUpdater.currentVersion.utf8)
        ]
        svc.setTXTRecord(NetService.data(fromTXTRecord: txt))
        svc.delegate = self
        svc.publish()
        self.service = svc
        self.isAdvertising = true
        AppLogger.shared.info("bonjour", "Advertising _lambda-ollama._tcp on port \(port) as '\(hostLabel)'")
    }

    func stop() {
        service?.stop()
        service = nil
        isAdvertising = false
    }
}

// MARK: - 4. Pro Coding Tools: Git Worktrees, Hunk-by-Hunk Patching & GitHub CLI (`gh`) Integration

struct GitWorktreeInfo: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var branch: String
    var isMain: Bool
}

struct GitHubPRSummary: Identifiable, Hashable, Sendable {
    var id: Int { number }
    var number: Int
    var title: String
    var state: String
    var headRefName: String
    var url: String
}

struct GitHubRunSummary: Identifiable, Hashable, Sendable {
    var id: Int64
    var name: String
    var status: String
    var conclusion: String
    var branch: String
    var url: String
}

enum GitProTools {
    private static func runProcess(_ executable: String, args: [String], cwd: URL, stdinData: Data? = nil) -> (exitCode: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extra + ":" + (env["PATH"] ?? "")
        p.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        if let stdinData {
            let inPipe = Pipe()
            p.standardInput = inPipe
            do {
                try p.run()
                inPipe.fileHandleForWriting.write(stdinData)
                try? inPipe.fileHandleForWriting.close()
            } catch {
                return (-1, "", error.localizedDescription)
            }
        } else {
            do { try p.run() }
            catch { return (-1, "", error.localizedDescription) }
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (
            p.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    static func findGHBinary() -> String? {
        for path in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"] {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// Creates an isolated git worktree under `~/.lambda-worktrees/<repo>/<branch-slug>` so multiple coding threads never collide.
    static func createIsolatedWorktree(from repoRoot: URL, slug: String) -> Result<(worktreeURL: URL, branch: String), ChatIssue> {
        let cleanSlug = slug
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let suffix = String(UUID().uuidString.prefix(5)).lowercased()
        let branchName = "lambda/\(cleanSlug.isEmpty ? "task" : String(cleanSlug.prefix(24)))-\(suffix)"

        let worktreesRoot = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".lambda-worktrees")
            .appending(path: repoRoot.lastPathComponent)
        try? FileManager.default.createDirectory(at: worktreesRoot, withIntermediateDirectories: true)
        let targetDir = worktreesRoot.appending(path: branchName.replacingOccurrences(of: "/", with: "-"))

        let res = runProcess("/usr/bin/git", args: ["worktree", "add", "-b", branchName, targetDir.path], cwd: repoRoot)
        if res.exitCode == 0 {
            return .success((targetDir, branchName))
        }
        let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(.message(err.isEmpty ? "Could not create git worktree (ensure folder is a git repo with at least one commit)." : err))
    }

    static func listWorktrees(in repoRoot: URL) -> [GitWorktreeInfo] {
        let res = runProcess("/usr/bin/git", args: ["worktree", "list", "--porcelain"], cwd: repoRoot)
        guard res.exitCode == 0 else { return [] }
        var out: [GitWorktreeInfo] = []
        var curPath = ""
        var curBranch = ""
        for line in res.stdout.components(separatedBy: "\n") {
            if line.hasPrefix("worktree ") {
                curPath = String(line.dropFirst("worktree ".count))
                curBranch = ""
            } else if line.hasPrefix("branch refs/heads/") {
                curBranch = String(line.dropFirst("branch refs/heads/".count))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty && !curPath.isEmpty {
                out.append(GitWorktreeInfo(path: curPath, branch: curBranch.isEmpty ? "detached" : curBranch, isMain: out.isEmpty))
                curPath = ""
                curBranch = ""
            }
        }
        if !curPath.isEmpty {
            out.append(GitWorktreeInfo(path: curPath, branch: curBranch.isEmpty ? "detached" : curBranch, isMain: out.isEmpty))
        }
        return out
    }

    static func removeWorktree(worktreeURL: URL, baseRepo: URL) -> Result<String, ChatIssue> {
        let res = runProcess("/usr/bin/git", args: ["worktree", "remove", "--force", worktreeURL.path], cwd: baseRepo)
        if res.exitCode == 0 { return .success("Removed isolated worktree.") }
        return .failure(.message(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// Reverts a single diff hunk from the working tree using `git apply --reverse`.
    static func revertHunk(patch: String, in root: URL) -> Result<String, ChatIssue> {
        guard let data = patch.data(using: .utf8) else { return .failure(.message("Invalid patch")) }
        let res = runProcess("/usr/bin/git", args: ["apply", "--reverse", "--whitespace=nowarn", "-"], cwd: root, stdinData: data)
        if res.exitCode == 0 { return .success("Reverted hunk cleanly.") }
        return .failure(.message(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// Stages a single diff hunk into the git index using `git apply --cached`.
    static func stageHunk(patch: String, in root: URL) -> Result<String, ChatIssue> {
        guard let data = patch.data(using: .utf8) else { return .failure(.message("Invalid patch")) }
        let res = runProcess("/usr/bin/git", args: ["apply", "--cached", "--whitespace=nowarn", "-"], cwd: root, stdinData: data)
        if res.exitCode == 0 { return .success("Staged hunk cleanly.") }
        return .failure(.message(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    static func fetchGitHubStatus(in root: URL) -> (prs: [GitHubPRSummary], runs: [GitHubRunSummary], available: Bool) {
        guard let gh = findGHBinary() else { return ([], [], false) }
        var prs: [GitHubPRSummary] = []
        var runs: [GitHubRunSummary] = []

        let prRes = runProcess(gh, args: ["pr", "list", "--limit", "6", "--json", "number,title,state,headRefName,url"], cwd: root)
        if prRes.exitCode == 0, let d = prRes.stdout.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for row in arr {
                if let num = row["number"] as? Int, let title = row["title"] as? String {
                    prs.append(GitHubPRSummary(
                        number: num,
                        title: title,
                        state: (row["state"] as? String) ?? "OPEN",
                        headRefName: (row["headRefName"] as? String) ?? "",
                        url: (row["url"] as? String) ?? ""
                    ))
                }
            }
        }

        let runRes = runProcess(gh, args: ["run", "list", "--limit", "5", "--json", "databaseId,name,status,conclusion,headBranch,url"], cwd: root)
        if runRes.exitCode == 0, let d = runRes.stdout.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for row in arr {
                let id = (row["databaseId"] as? Int64) ?? Int64((row["databaseId"] as? Int) ?? 0)
                if id > 0, let name = row["name"] as? String {
                    runs.append(GitHubRunSummary(
                        id: id,
                        name: name,
                        status: (row["status"] as? String) ?? "",
                        conclusion: (row["conclusion"] as? String) ?? "",
                        branch: (row["headBranch"] as? String) ?? "",
                        url: (row["url"] as? String) ?? ""
                    ))
                }
            }
        }
        return (prs, runs, prRes.exitCode == 0 || runRes.exitCode == 0)
    }

    static func fetchFailedCILog(runID: Int64, in root: URL) -> String {
        guard let gh = findGHBinary() else { return "GitHub CLI (`gh`) is not installed." }
        let res = runProcess(gh, args: ["run", "view", "\(runID)", "--log-failed"], cwd: root)
        let text = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return String(text.suffix(6000)) }
        return res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fetchPRComments(number: Int, in root: URL) -> String {
        guard let gh = findGHBinary() else { return "GitHub CLI (`gh`) is not installed." }
        let res = runProcess(gh, args: ["pr", "view", "\(number)", "--comments"], cwd: root)
        return String(res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).prefix(6000))
    }
}
