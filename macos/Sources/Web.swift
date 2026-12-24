import Foundation

struct Source: Codable, Hashable, Sendable {
    let title: String
    let url: URL
}

struct Page: Decodable, Sendable {
    let title: String
    let url: URL
    let text: String
    var source: Source { Source(title: title, url: url) }
}

func browse(_ q: String, fast: Bool) async throws -> [Page] {
    #if QA
    let script = ProcessInfo.processInfo.environment["WEB_SCRIPT"] ?? URL(fileURLWithPath: "web.py").path
    #else
    guard let script = Bundle.main.path(forResource: "web", ofType: "py") else {
        throw ChatIssue.message("Web reader missing.")
    }
    #endif

    let pythonPath = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3")
        ? "/opt/homebrew/bin/python3"
        : "/usr/bin/python3"

    let payload = try JSONSerialization.data(withJSONObject: ["q": q, "limit": fast ? 4300 : 10500])
    try Task.checkCancellation()

    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: pythonPath)
    process.arguments = ["-I", "-B", script]
    process.standardInput = input
    process.standardOutput = output

    return try await withTaskCancellationHandler {
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try process.run()
                    try input.fileHandleForWriting.write(contentsOf: payload)
                    try input.fileHandleForWriting.close()
                    let raw = try output.fileHandleForReading.readToEnd() ?? Data()
                    process.waitUntilExit()
                    continuation.resume(returning: raw)
                } catch {
                    if process.isRunning { process.terminate() }
                    continuation.resume(throwing: error)
                }
            }
        }
        try Task.checkCancellation()
        guard let pages = try? JSONDecoder().decode([Page].self, from: data), !pages.isEmpty else {
            throw ChatIssue.message(
                q.contains("://")
                    ? "Couldn’t read all links. Try one public HTTPS text page or paste the text."
                    : "No readable matches. Try different keywords or paste a public HTTPS link."
            )
        }
        return pages
    } onCancel: {
        if process.isRunning { process.terminate() }
    }
}
