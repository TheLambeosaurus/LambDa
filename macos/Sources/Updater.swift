import Foundation

// MARK: - Manual GitHub Releases Update Checker (Zero automatic network calls!)

struct UpdateCheckResult: Equatable, Sendable {
    var currentVersion: String
    var latestVersion: String
    var releaseTitle: String
    var releaseNotes: String
    var downloadURL: URL
    var zipDownloadURL: URL? = nil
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

        // Prefer direct .dmg asset for manual download and .zip asset for 1-click in-app auto-update
        var bestURL = htmlURL
        var zipURL: URL? = nil
        if let assets = obj["assets"] as? [[String: Any]] {
            if let dmg = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }),
               let dl = (dmg["browser_download_url"] as? String).flatMap(URL.init(string:)) {
                bestURL = dl
            }
            if let zip = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".zip") }),
               let dl = (zip["browser_download_url"] as? String).flatMap(URL.init(string:)) {
                zipURL = dl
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
            zipDownloadURL: zipURL,
            hasUpdate: newer
        )
    }

    /// 1-Click In-App Updater: downloads release .zip, extracts via ditto, verifies bundle ID & codesign, swaps app bundle cleanly, and relaunches.
    static func downloadAndInstallUpdate(
        from zipURL: URL,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws {
        guard zipURL.scheme?.lowercased() == "https" else {
            throw ChatIssue.message("Update URL must use HTTPS.")
        }
        let targetApp = Bundle.main.bundleURL
        guard targetApp.pathExtension == "app" else {
            throw ChatIssue.message("In-app auto-update is only available when running from LambDa.app.")
        }

        onStatus("Downloading LambDa update…")
        let conf = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: conf)
        defer { session.invalidateAndCancel() }
        let (tempZip, resp) = try await session.download(from: zipURL)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ChatIssue.message("Failed to download release archive from GitHub.")
        }

        let stageDir = FileManager.default.temporaryDirectory.appending(path: "lambda-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
        let localZip = stageDir.appending(path: "update.zip")
        try FileManager.default.moveItem(at: tempZip, to: localZip)

        onStatus("Unpacking & verifying bundle…")
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-xk", localZip.path, stageDir.path]
        try unpack.run()
        unpack.waitUntilExit()
        guard unpack.terminationStatus == 0 else {
            throw ChatIssue.message("Could not extract downloaded update archive.")
        }

        let extractedApp = stageDir.appending(path: "LambDa.app")
        guard FileManager.default.fileExists(atPath: extractedApp.path),
              let newBundle = Bundle(url: extractedApp),
              newBundle.bundleIdentifier == "com.trentonrobison.lambda" else {
            throw ChatIssue.message("Downloaded archive did not contain a valid LambDa.app bundle.")
        }

        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", extractedApp.path]
        try verify.run()
        verify.waitUntilExit()
        guard verify.terminationStatus == 0 else {
            throw ChatIssue.message("Code signature verification failed for downloaded update.")
        }

        onStatus("Installing update & restarting LambDa…")
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptPath = stageDir.appending(path: "swap_and_relaunch.sh")
        let script = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf "\(targetApp.path)"
        /usr/bin/ditto "\(extractedApp.path)" "\(targetApp.path)"
        /usr/bin/open "\(targetApp.path)"
        rm -rf "\(stageDir.path)"
        """
        try script.write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [scriptPath.path]
        try launcher.run()
    }
}
