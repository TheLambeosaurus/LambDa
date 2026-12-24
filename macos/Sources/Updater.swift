import Foundation

// MARK: - Manual GitHub Releases Update Checker (Zero automatic network calls!)

struct UpdateCheckResult: Equatable, Sendable {
    var currentVersion: String
    var latestVersion: String
    var releaseTitle: String
    var releaseNotes: String
    var downloadURL: URL
    var hasUpdate: Bool
}

enum AppUpdater {
    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.0"
    }

    static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let pa = a.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").compactMap { Int($0) }
        let pb = b.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").compactMap { Int($0) }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }

    static func checkGitHubRelease(repo: String) async throws -> UpdateCheckResult {
        let cleanRepo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanRepo.contains("/"), !cleanRepo.contains(" ") else {
            throw ChatIssue.message("Set your GitHub repo as 'owner/repo' (for example 'trenton/lambda').")
        }
        guard let url = URL(string: "https://api.github.com/repos/\(cleanRepo)/releases/latest") else {
            throw ChatIssue.message("Invalid GitHub repository path.")
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("LambDa/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let conf = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: conf)
        defer { session.invalidateAndCancel() }

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 404 {
                throw ChatIssue.message("No GitHub Releases published yet for \(cleanRepo).")
            }
            if !(200...299).contains(http.statusCode) {
                throw ChatIssue.message("GitHub returned HTTP \(http.statusCode).")
            }
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String else {
            throw ChatIssue.message("Unexpected release response from GitHub.")
        }

        let htmlURL = (obj["html_url"] as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://github.com/\(cleanRepo)/releases/latest")!

        // Prefer direct .dmg asset download link if attached to the release
        var bestURL = htmlURL
        if let assets = obj["assets"] as? [[String: Any]] {
            if let dmg = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }),
               let dl = (dmg["browser_download_url"] as? String).flatMap(URL.init(string:)) {
                bestURL = dl
            }
        }

        let cleanLatest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let newer = compareVersions(currentVersion, cleanLatest) == .orderedAscending

        return UpdateCheckResult(
            currentVersion: currentVersion,
            latestVersion: cleanLatest,
            releaseTitle: (obj["name"] as? String) ?? "LambDa \(cleanLatest)",
            releaseNotes: String(((obj["body"] as? String) ?? "").prefix(1200)),
            downloadURL: bestURL,
            hasUpdate: newer
        )
    }
}
