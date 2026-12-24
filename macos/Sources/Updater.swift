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
        func parse(_ raw: String) -> (nums: [Int], prerelease: String?) {
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let noBuild = trimmed.split(separator: "+", maxSplits: 1).first.map(String.init) ?? trimmed
            let parts = noBuild.split(separator: "-", maxSplits: 1)
            let nums = String(parts[0]).split(separator: ".").compactMap { Int($0) }
            let pre = parts.count > 1 ? String(parts[1]).lowercased() : nil
            return (nums, pre)
        }
        let pa = parse(a)
        let pb = parse(b)
        let count = max(pa.nums.count, pb.nums.count)
        for i in 0..<count {
            let va = i < pa.nums.count ? pa.nums[i] : 0
            let vb = i < pb.nums.count ? pb.nums[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        // Final release (nil prerelease) is strictly newer than any prerelease (e.g. 4.0-rc1 < 4.0)
        switch (pa.prerelease, pb.prerelease) {
        case (nil, nil): return .orderedSame
        case (_?, nil): return .orderedAscending
        case (nil, _?): return .orderedDescending
        case (let x?, let y?): return x.compare(y, options: .numeric)
        }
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
