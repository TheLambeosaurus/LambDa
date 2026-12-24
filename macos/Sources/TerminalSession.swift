import Foundation
import SwiftUI
import AppKit

// MARK: - ANSI Escape Code Renderer for Terminal Output

enum ANSIRenderer {
    static func render(_ raw: String) -> AttributedString {
        // Strip non-color CSI (cursor/erase), OSC (window title), and CR noise while preserving SGR color codes (\e[...m)
        let cleaned = raw
            .replacingOccurrences(of: "\u{001B}\\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\\\)", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{001B}\\[[0-9;?]*[A-Za-ln-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")

        let out = NSMutableAttributedString()
        var currentColor: NSColor = .labelColor
        var isBold = false

        let pattern = "\u{001B}\\[([0-9;]*)m"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return AttributedString(cleaned)
        }

        let ns = cleaned as NSString
        let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
        var cursor = 0

        func appendSegment(_ range: NSRange) {
            guard range.length > 0 else { return }
            let text = ns.substring(with: range)
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: isBold ? .bold : .regular)
            out.append(NSAttributedString(string: text, attributes: [
                .foregroundColor: currentColor,
                .font: font
            ]))
        }

        for m in matches {
            if m.range.location > cursor {
                appendSegment(NSRange(location: cursor, length: m.range.location - cursor))
            }
            let codeStr = ns.substring(with: m.range(at: 1))
            let codes = codeStr.isEmpty ? [0] : codeStr.split(separator: ";").compactMap { Int($0) }
            for c in codes {
                switch c {
                case 0:
                    currentColor = .labelColor
                    isBold = false
                case 1:
                    isBold = true
                case 22:
                    isBold = false
                case 30, 90: currentColor = .secondaryLabelColor
                case 31, 91: currentColor = .systemRed
                case 32, 92: currentColor = .systemGreen
                case 33, 93: currentColor = .systemYellow
                case 34, 94: currentColor = .systemBlue
                case 35, 95: currentColor = .systemPurple
                case 36, 96: currentColor = .systemTeal
                case 37, 97, 39: currentColor = .labelColor
                default: break
                }
            }
            cursor = NSMaxRange(m.range)
        }
        if cursor < ns.length {
            appendSegment(NSRange(location: cursor, length: ns.length - cursor))
        }
        return AttributedString(out)
    }

    static func strip(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\u{001B}\\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\\\)", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{001B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")
    }
}

// MARK: - Stateful Local Terminal Session (Persistent cwd, Live Streaming, ↑/↓ History, Ctrl+C)

struct TerminalEntry: Identifiable, Sendable {
    var id = UUID()
    var cwdDisplay: String
    var command: String
    var output: String = ""
    var exitCode: Int? = nil
    var running: Bool = true
    var durationSeconds: Double? = nil
}

@MainActor final class StatefulTerminal: ObservableObject {
    @Published var cwd: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published var entries: [TerminalEntry] = []
    @Published var input: String = ""
    @Published var running: Bool = false

    private var previousCWD: URL? = nil
    private var commandHistory: [String] = []
    private var historyIndex: Int? = nil
    private var activeProcess: Process? = nil
    private let outputQueue = DispatchQueue(label: "lambda.terminal.output")

    var shortCWD: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let p = cwd.path
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~/" + String(p.dropFirst(home.count + 1)) }
        return cwd.lastPathComponent
    }

    func syncWorkspace(_ root: URL?) {
        if let root, root != cwd {
            previousCWD = cwd
            cwd = root
        }
    }

    func historyUp() {
        guard !commandHistory.isEmpty else { return }
        if let idx = historyIndex {
            historyIndex = max(0, idx - 1)
        } else {
            historyIndex = commandHistory.count - 1
        }
        if let idx = historyIndex {
            input = commandHistory[idx]
        }
    }

    func historyDown() {
        guard let idx = historyIndex else { return }
        if idx + 1 < commandHistory.count {
            historyIndex = idx + 1
            input = commandHistory[idx + 1]
        } else {
            historyIndex = nil
            input = ""
        }
    }

    func clear() {
        entries.removeAll()
    }

    func interrupt() {
        guard let p = activeProcess, p.isRunning else { return }
        let pid = p.processIdentifier
        // Signal both child processes and the shell itself cleanly
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-INT", "-P", "\(pid)"]
        try? killer.run()
        kill(pid, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { [weak p] in
            if let p, p.isRunning {
                let termKids = Process()
                termKids.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                termKids.arguments = ["-TERM", "-P", "\(pid)"]
                try? termKids.run()
                p.terminate()
            }
        }
    }

    func runCurrentInput(onFinish: (() -> Void)? = nil) {
        let cmd = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !running else { return }

        if cmd == "clear" {
            input = ""
            clear()
            return
        }

        if commandHistory.last != cmd {
            commandHistory.append(cmd)
        }
        historyIndex = nil
        input = ""
        running = true

        let entryID = UUID()
        entries.append(TerminalEntry(id: entryID, cwdDisplay: shortCWD, command: cmd, output: "", exitCode: nil, running: true))

        let startCWD = cwd
        let oldPWD = previousCWD?.path ?? startCWD.path
        let escapedOldPWD = oldPWD.replacingOccurrences(of: "'", with: "'\\''")
        let escapedStartCWD = startCWD.path.replacingOccurrences(of: "'", with: "'\\''")
        let sentinel = "__LAMBDA_CWD_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))__"
        let statefulScript = """
        cd -q '\(escapedOldPWD)' 2>/dev/null
        cd -q '\(escapedStartCWD)' 2>/dev/null
        \(cmd)
        __ec=$?
        printf '\\n\(sentinel)%s\\n' "$(pwd)"
        exit $__ec
        """
        let startTime = Date()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", statefulScript]
        proc.currentDirectoryURL = startCWD
        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        if !basePath.contains("/opt/homebrew/bin") {
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + basePath
        }
        env["OLDPWD"] = oldPWD
        env["TERM"] = "xterm-256color"
        env["CLICOLOR_FORCE"] = "1"
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        activeProcess = proc

        let readHandle = pipe.fileHandleForReading
        var rawAccumulated = ""
        let outQ = outputQueue

        readHandle.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let str = String(data: chunk, encoding: .utf8) else { return }
            outQ.async {
                rawAccumulated += str
                if rawAccumulated.utf8.count > 52_000 {
                    rawAccumulated = String(rawAccumulated.suffix(40_000))
                }
                let snapshot = rawAccumulated
                Task { @MainActor [weak self] in
                    guard let self, let idx = self.entries.firstIndex(where: { $0.id == entryID }), self.entries[idx].running else { return }
                    if let range = snapshot.range(of: sentinel) {
                        var cleaned = String(snapshot[..<range.lowerBound])
                        if cleaned.hasSuffix("\n") { cleaned.removeLast() }
                        self.entries[idx].output = cleaned
                    } else {
                        self.entries[idx].output = snapshot
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] p in
            readHandle.readabilityHandler = nil
            let tail = (try? readHandle.readToEnd()) ?? Data()
            let tailStr = String(data: tail, encoding: .utf8) ?? ""
            let code = Int(p.terminationStatus)
            let elapsed = Date().timeIntervalSince(startTime)

            outQ.async {
                rawAccumulated += tailStr
                var combined = rawAccumulated
                var resolvedNewCWD: String? = nil
                if let range = combined.range(of: sentinel) {
                    let after = combined[range.upperBound...]
                    resolvedNewCWD = after.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    combined = String(combined[..<range.lowerBound])
                    if combined.hasSuffix("\n") { combined.removeLast() }
                }
                let finalOutput = combined.trimmingCharacters(in: .newlines)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let newPath = resolvedNewCWD, !newPath.isEmpty {
                        let newURL = URL(fileURLWithPath: newPath)
                        if newURL != startCWD {
                            self.previousCWD = startCWD
                            self.cwd = newURL
                        }
                    }
                    if let idx = self.entries.firstIndex(where: { $0.id == entryID }) {
                        self.entries[idx].output = finalOutput
                        self.entries[idx].exitCode = code
                        self.entries[idx].running = false
                        self.entries[idx].durationSeconds = elapsed
                    }
                    self.activeProcess = nil
                    self.running = false
                    onFinish?()
                }
            }
        }

        do {
            try proc.run()
        } catch {
            readHandle.readabilityHandler = nil
            if let idx = entries.firstIndex(where: { $0.id == entryID }) {
                entries[idx].output = "Failed to run: \(error.localizedDescription)"
                entries[idx].exitCode = -1
                entries[idx].running = false
            }
            activeProcess = nil
            running = false
        }
    }
}
